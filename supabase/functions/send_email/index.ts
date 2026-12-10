import nodemailer from "npm:nodemailer";
import { createClient } from "npm:@supabase/supabase-js";

// Generic SMTP sender used by invoices, payslips, reports and system mail.
//
// Who may send:
//   * server callers using the service role (send-subscription-email, the
//     notify_admin_user_created trigger): trusted, not counted;
//   * a signed-in user of a firm: counted against the firm's plan.
// Anything else (the public anon key, no token) is refused, so the function
// can't be used to send mail as Avdok without an account.
//
// Counting (see migration 20261207150000_email_limits_and_usage.sql):
//   * recipients outside the firm   -> 'business', against
//     subscriptions.max_emails_per_month for the current IST month;
//   * recipients who are firm users -> 'internal', never counted;
//   * purpose: 'verification' to a new address -> 'verification', not
//     counted, at most VERIFICATION_PER_DAY per firm per rolling 24 hours.
// A firm whose plan is inactive (no trial picked, trial over, plan expired)
// can't send business mail.
//
// Errors the app reacts to (HTTP 429 / 403, JSON { success:false, error }):
//   EMAIL_LIMIT_REACHED (with used, limit, resets_at), PLAN_INACTIVE,
//   VERIFICATION_LIMIT_REACHED.
//
// Every send logs the SMTP server's own reply (accepted / rejected / response
// line) so a mail that is "sent" but never arrives can be traced. A send the
// server did not accept for the recipient is reported as a failure.

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const VERIFICATION_PER_DAY = 30;
const DAY_MS = 86400000;

type Kind = "business" | "internal" | "verification";

function reply(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    headers: { ...corsHeaders, "Content-Type": "application/json" },
    status,
  });
}

// The gateway has already verified the JWT signature (verify_jwt), so its
// payload can be read as-is.
function jwtRole(token: string): string | null {
  try {
    const part = token.split(".")[1];
    if (!part) return null;
    const json = atob(part.replace(/-/g, "+").replace(/_/g, "/"));
    return (JSON.parse(json)?.role as string) ?? null;
  } catch {
    return null;
  }
}

function recipientList(to: unknown): string[] {
  const raw = Array.isArray(to) ? to.map(String) : String(to ?? "").split(/[,;]/);
  return raw
    .map((r) => {
      // "Name <a@b.com>" -> a@b.com
      const m = r.match(/<([^>]+)>/);
      return (m ? m[1] : r).trim().toLowerCase();
    })
    .filter((r) => r.includes("@"));
}

// 00:00 IST on the 1st of next month, when the monthly count starts again.
function nextIstMonthStart(): string {
  const ist = new Date(Date.now() + 5.5 * 3600 * 1000);
  const firstNext = Date.UTC(ist.getUTCFullYear(), ist.getUTCMonth() + 1, 1);
  return new Date(firstNext - 5.5 * 3600 * 1000).toISOString();
}

// paid_upto_date (IST date) / trial_ends_at, as in lib/services/plan_access.dart.
function planActive(firm: Record<string, unknown>): boolean {
  const paid = firm.paid_upto_date as string | null;
  if (paid) {
    const todayIst = new Date(Date.now() + 5.5 * 3600 * 1000).toISOString().slice(0, 10);
    return todayIst <= String(paid).slice(0, 10);
  }
  const trial = firm.trial_ends_at as string | null;
  return !!trial && Date.now() < new Date(trial).getTime();
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const { to, subject, html, text, skip_user_check, attachments, purpose } =
      await req.json();

    if (!to || !subject) {
      throw new Error("Missing required fields: to, subject");
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    // ── Who is sending ────────────────────────────────────────────────────
    const token = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
    const trusted = token !== "" &&
      (token === supabaseServiceKey || jwtRole(token) === "service_role");

    let firmId: string | null = null;
    let senderId: string | null = null;
    let kind: Kind = "internal";
    let counted = 0;
    const recipients = recipientList(to);
    if (recipients.length === 0) throw new Error("No valid recipient address");

    if (!trusted) {
      const { data: auth, error: authErr } = await supabaseAdmin.auth.getUser(token);
      if (authErr || !auth?.user) {
        return reply({ success: false, error: "UNAUTHORIZED", message: "Please sign in again." }, 401);
      }
      senderId = auth.user.id;
      const { data: me } = await supabaseAdmin
        .from("users")
        .select("firm_id")
        .eq("user_id", senderId)
        .or("row_deleted.is.null,row_deleted.eq.false")
        .limit(1)
        .maybeSingle();
      firmId = (me?.firm_id as string | null) ?? null;

      if (firmId) {
        // Recipients who are users of the same firm (or the sender) are internal.
        const { data: members } = await supabaseAdmin
          .from("users")
          .select("email")
          .eq("firm_id", firmId)
          .or("row_deleted.is.null,row_deleted.eq.false");
        const internal = new Set(
          ((members ?? []) as { email: string | null }[])
            .map((m) => (m.email ?? "").trim().toLowerCase())
            .filter(Boolean),
        );
        if (auth.user.email) internal.add(auth.user.email.toLowerCase());
        const external = recipients.filter((r) => !internal.has(r)).length;

        if (external === 0) {
          kind = "internal";
        } else if (purpose === "verification" && !attachments) {
          kind = "verification";
          const since = new Date(Date.now() - DAY_MS).toISOString();
          const { count } = await supabaseAdmin
            .from("email_send_log")
            .select("id", { count: "exact", head: true })
            .eq("firm_id", firmId)
            .eq("kind", "verification")
            .gte("created_at", since);
          if ((count ?? 0) >= VERIFICATION_PER_DAY) {
            return reply({
              success: false,
              error: "VERIFICATION_LIMIT_REACHED",
              message: "Too many verification emails today. Please try again tomorrow.",
            }, 429);
          }
        } else {
          kind = "business";
          counted = external;
          const { data: firm } = await supabaseAdmin
            .from("firms")
            .select("subscription_id, paid_upto_date, trial_ends_at")
            .eq("id", firmId)
            .maybeSingle();
          if (!firm || !planActive(firm)) {
            return reply({
              success: false,
              error: "PLAN_INACTIVE",
              message: "Your plan is not active. Please subscribe to send emails.",
            }, 403);
          }
          const { data: plan } = await supabaseAdmin
            .from("subscriptions")
            .select("max_emails_per_month")
            .eq("id", firm.subscription_id)
            .maybeSingle();
          const limit = Number(plan?.max_emails_per_month ?? 0);
          if (limit > 0) {
            const { data: usedData } = await supabaseAdmin.rpc(
              "firm_emails_used_this_month",
              { p_firm: firmId },
            );
            const used = Number(usedData ?? 0);
            if (used + external > limit) {
              return reply({
                success: false,
                error: "EMAIL_LIMIT_REACHED",
                message: `You have used all ${limit} emails included in your plan this month.`,
                used,
                limit,
                resets_at: nextIstMonthStart(),
              }, 429);
            }
          }
        }
      } else {
        // Signed in but not in a firm yet (onboarding): only mail to oneself.
        const own = (auth.user.email ?? "").toLowerCase();
        if (recipients.some((r) => r !== own)) {
          return reply({ success: false, error: "NO_FIRM", message: "Create your firm first." }, 403);
        }
      }
    }

    if (!skip_user_check) {
      // Check if user already exists in Supabase Auth
      const { data: { users }, error: listError } = await supabaseAdmin.auth.admin.listUsers();
      if (listError) {
        console.error("Error listing users:", listError);
      } else {
        const userExists = users.some((u: any) => recipients.includes(u.email?.toLowerCase()));
        if (userExists) {
          return reply({
            success: false,
            error: "USER_ALREADY_EXISTS",
            message: "User already exists with this email",
          }); // 200 with a specific error code for the client to handle
        }
      }
    }

    // ── Send ──────────────────────────────────────────────────────────────
    const host = Deno.env.get("SMTP_HOSTNAME");
    const portStr = Deno.env.get("SMTP_PORT");
    const user = Deno.env.get("SMTP_USERNAME");
    const pass = Deno.env.get("SMTP_PASSWORD");
    const senderEmail = Deno.env.get("SMTP_SENDER_EMAIL");
    const senderName = Deno.env.get("SMTP_SENDER_NAME");

    if (!host || !user || !pass || !senderEmail) {
      throw new Error("Missing SMTP credentials in environment secrets");
    }

    const port = parseInt(portStr || "587");
    const transporter = nodemailer.createTransport({
      host,
      port,
      secure: port === 465,
      auth: { user, pass },
    });

    const attachmentSummary = Array.isArray(attachments)
      ? attachments.map((a: any) => ({
        filename: a?.filename,
        contentType: a?.contentType,
        base64Length: typeof a?.content === "string" ? a.content.length : null,
      }))
      : [];

    const info = await transporter.sendMail({
      from: `"${senderName || "Avdok"}" <${senderEmail}>`,
      to,
      subject,
      text,
      html,
      attachments,
    });

    const accepted = (info.accepted ?? []).map(String);
    const rejected = (info.rejected ?? []).map(String);

    console.log("send_email result", JSON.stringify({
      smtpHost: host,
      smtpPort: port,
      to,
      subject,
      kind: trusted ? "server" : kind,
      firmId,
      attachments: attachmentSummary,
      messageId: info.messageId,
      response: info.response,
      accepted,
      rejected,
      envelope: info.envelope,
    }));

    if (accepted.length === 0 || rejected.length > 0) {
      return reply({
        success: false,
        error: "SMTP_REJECTED",
        message: info.response ?? "Recipient rejected by mail server",
        accepted,
        rejected,
      }, 400);
    }

    // Count only what was actually sent.
    if (firmId) {
      const { error: logErr } = await supabaseAdmin.from("email_send_log").insert({
        firm_id: firmId,
        sent_by: senderId,
        kind,
        recipients: kind === "business" ? counted : recipients.length,
        subject: String(subject).slice(0, 200),
      });
      if (logErr) console.error("send_email log insert failed", logErr.message);
    }

    return reply({
      success: true,
      messageId: info.messageId,
      response: info.response,
      accepted,
    });
  } catch (error) {
    console.error("send_email failed", (error as Error).message);
    return reply({ success: false, error: (error as Error).message }, 400);
  }
});
