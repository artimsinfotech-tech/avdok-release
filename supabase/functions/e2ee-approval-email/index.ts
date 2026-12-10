// Sends a waiting member's approval request to the ONE approver they chose:
// an app push (public.notifications → send-notification) and an email.
//
// Called by the waiting member's app, with their own session:
//
//   { "request": "<approver auth uid>" }   ask this approver (or switch)
//   { "resend": true }                     tell the same approver again
//
// The approver must be one the member may ask (an admin, or someone with
// the Login Approval permission above them in the designation tree, who
// is approved themselves): public.e2ee_check_approver decides, never the
// caller (migration 20261209200000_e2ee_login_approvers.sql). The same
// approver is told at most once every RESEND_WINDOW_MIN minutes
// (subscription_email_log). The approver approves in the app, confirming
// with their own login password.

import { createClient } from "@supabase/supabase-js";

// No generated database types here: rows are read as plain records.
// deno-lint-ignore no-explicit-any
type Supabase = any;

const RESEND_WINDOW_MIN = 5;
// The web app opens the approve dialog for this link once signed in
// (NotificationRouter.openFromWebLink).
const APPROVE_URL = "https://app.avdok.com/?open=e2ee_approvals";
const UUID_RE = /^[0-9a-f-]{36}$/i;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function esc(v: unknown): string {
  return String(v ?? "").replace(/[&<>"']/g, (c) =>
    ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!
  );
}

/** Claims (kind, ref) once; false when it was already claimed. */
async function claim(
  supabase: Supabase,
  kind: string,
  ref: string,
  firmId: string,
  recipient: string,
): Promise<boolean> {
  const { error } = await supabase.from("subscription_email_log").insert({
    kind,
    ref,
    firm_id: firmId,
    recipient,
  });
  if (!error) return true;
  if (error.code === "23505") return false;
  throw new Error("claim failed: " + error.message);
}

async function release(supabase: Supabase, kind: string, ref: string) {
  await supabase.from("subscription_email_log").delete().eq("kind", kind).eq(
    "ref",
    ref,
  );
}

type Person = { userId: string; name: string; email: string | null };

type Waiting = {
  firmId: string;
  firmName: string;
  memberName: string;
  memberEmail: string;
  publicKey: string;
};

async function activeUser(
  supabase: Supabase,
  userId: string,
): Promise<Record<string, unknown> | null> {
  const { data } = await supabase
    .from("users")
    .select("firm_id, name, email")
    .eq("user_id", userId)
    .or("row_deleted.is.null,row_deleted.eq.false")
    .or("terminated.is.null,terminated.eq.false")
    .order("created_at", { ascending: true })
    .limit(1)
    .maybeSingle();
  return data ?? null;
}

/** The member's waiting state now, or why there is nothing to send. */
async function waitingState(
  supabase: Supabase,
  userId: string,
): Promise<Waiting | string> {
  const { data: key } = await supabase
    .from("e2ee_user_keys")
    .select("public_key")
    .eq("user_id", userId)
    .maybeSingle();
  if (!key?.public_key) return "no_key";

  const member = await activeUser(supabase, userId);
  if (!member?.firm_id) return "no_member";

  const { data: firm } = await supabase
    .from("firms")
    .select("firm_name, e2ee_state, e2ee_key_version")
    .eq("id", member.firm_id)
    .maybeSingle();
  if (!firm || !["migrating", "on"].includes(firm.e2ee_state as string)) {
    return "firm_not_secured";
  }

  const { count } = await supabase
    .from("e2ee_key_shares")
    .select("user_id", { count: "exact", head: true })
    .eq("firm_id", member.firm_id)
    .eq("user_id", userId)
    .eq("key_version", firm.e2ee_key_version);
  if ((count ?? 0) > 0) return "already_approved";

  return {
    firmId: member.firm_id as string,
    firmName: (firm.firm_name as string | null) ?? "your firm",
    memberName: (member.name as string | null)?.trim() || "A team member",
    memberEmail: (member.email as string | null) ?? "",
    publicKey: key.public_key as string,
  };
}

function approvalMail(approverName: string, w: Waiting) {
  const title = `${w.memberName} is waiting for your approval`;
  const html = `<!doctype html><html><body style="margin:0;padding:24px;background:#f4f5f7;font-family:Arial,Helvetica,sans-serif;color:#1f2937;">
<div style="max-width:560px;margin:0 auto;background:#ffffff;border-radius:8px;padding:28px;">
<h2 style="margin:0 0 16px;font-size:20px;">${esc(title)}</h2>
<p style="margin:0 0 12px;">Hello${approverName ? " " + esc(approverName) : ""},</p>
<p style="margin:0 0 12px;"><b>${esc(w.memberName)}</b>${w.memberEmail ? ` (${esc(w.memberEmail)})` : ""} signed in to Avdok and asked you to approve them, so they can open <b>${esc(w.firmName)}</b>'s end-to-end encrypted data.</p>
<p style="margin:0 0 8px;"><b>To approve:</b> open Avdok (or tap the notification), tap <b>Approve</b> and confirm with your login password. You can also find the request in Settings → Account → Member Approvals.</p>
<p style="margin:16px 0 20px;"><a href="${APPROVE_URL}" style="display:inline-block;background:#ea580c;color:#ffffff;text-decoration:none;font-weight:bold;padding:10px 20px;border-radius:6px;">Open Avdok to approve</a></p>
<p style="margin:0;color:#6b7280;font-size:13px;">If you don't know this person, do not approve.</p>
<p style="margin:24px 0 0;font-size:12px;color:#6b7280;">This is an automated message from Avdok.</p>
</div></body></html>`;
  const text = `${title}\n\n${w.memberName}${w.memberEmail ? ` (${w.memberEmail})` : ""} signed in to Avdok and asked you to approve them, so they can open ${w.firmName}'s end-to-end encrypted data.\n\n` +
    `To approve: open Avdok (or tap the notification), tap Approve and confirm with your login password. You can also find the request in Settings > Account > Member Approvals.\n` +
    `Open Avdok to approve: ${APPROVE_URL}\n` +
    `If you don't know this person, do not approve.`;
  return {
    subject: `Approval needed: ${w.memberName} is waiting to open your firm's data`,
    html,
    text,
  };
}

async function sendMail(
  supabaseUrl: string,
  serviceKey: string,
  to: string,
  mail: { subject: string; html: string; text: string },
) {
  const res = await fetch(`${supabaseUrl}/functions/v1/send_email`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${serviceKey}`,
    },
    body: JSON.stringify({ to, ...mail, skip_user_check: true }),
  });
  const out = await res.json().catch(() => ({}));
  if (!res.ok || !out?.success) {
    throw new Error(
      `send_email failed (${res.status}): ${out?.error ?? out?.message ?? "unknown"}`,
    );
  }
}

/**
 * Tells [approver] that [w]'s member waits for them: push + email, once
 * per window. "too_soon" when this approver was told within the window.
 */
async function tell(
  supabase: Supabase,
  supabaseUrl: string,
  serviceKey: string,
  memberId: string,
  w: Waiting,
  approver: Person,
): Promise<Record<string, unknown>> {
  const windowMs = RESEND_WINDOW_MIN * 60_000;
  const bucket = Math.floor(Date.now() / windowMs);
  const ref = `${memberId}:${w.publicKey}:${approver.userId}:${bucket}`;

  if (!(await claim(supabase, "e2ee_waiting_push", ref, w.firmId, approver.userId))) {
    const wait = Math.ceil(((bucket + 1) * windowMs - Date.now()) / 1000);
    return { too_soon: true, retry_in_seconds: wait, approver_name: approver.name };
  }
  const result: Record<string, unknown> = {
    sent: true,
    approver_name: approver.name,
  };
  const { error } = await supabase.from("notifications").insert({
    title: "Approval request",
    text: `${w.memberName} is waiting for your approval to open the firm's data. Tap to approve.`,
    route_page: "e2ee_approvals",
    with_sound: true,
    send_to: [approver.userId],
  });
  if (error) {
    await release(supabase, "e2ee_waiting_push", ref);
    throw new Error("push: " + error.message);
  }

  if (approver.email) {
    const mailRef = `${ref}:${approver.email.toLowerCase()}`;
    if (await claim(supabase, "e2ee_waiting_email", mailRef, w.firmId, approver.email)) {
      try {
        await sendMail(supabaseUrl, serviceKey, approver.email, approvalMail(approver.name, w));
        result.email = "sent";
      } catch (e) {
        await release(supabase, "e2ee_waiting_email", mailRef);
        console.error("[e2ee-approval-email] mail: " + String(e));
        result.email = "failed";
      }
    }
  }
  return result;
}

Deno.serve(async (req) => {
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceKey) {
    return json({ error: "server misconfigured" }, 500);
  }
  const body = await req.json().catch(() => ({})) as {
    request?: string;
    resend?: boolean;
  };
  const supabase = createClient(supabaseUrl, serviceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  // The caller is the waiting member: their session decides who.
  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data: auth } = await supabase.auth.getUser(token);
  const memberId = auth?.user?.id;
  if (!memberId) return json({ error: "sign in again" }, 401);

  try {
    const w = await waitingState(supabase, memberId);
    if (typeof w === "string") return json({ skipped: w });

    // Whom to tell: the one chosen now, or (resend) the one asked before
    // for this key.
    let approverId: string;
    if (typeof body.request === "string") {
      approverId = body.request;
      if (!UUID_RE.test(approverId)) return json({ error: "bad approver" }, 400);
    } else if (body.resend === true) {
      const { data: r } = await supabase
        .from("e2ee_approval_requests")
        .select("approver_id, public_key")
        .eq("user_id", memberId)
        .maybeSingle();
      if (!r || r.public_key !== w.publicKey) return json({ skipped: "no_request" });
      approverId = r.approver_id as string;
    } else {
      return json({ error: "request or resend required" }, 400);
    }

    const { data: allowed, error: checkError } = await supabase.rpc(
      "e2ee_check_approver",
      { p_member: memberId, p_approver: approverId },
    );
    if (checkError) throw new Error("check: " + checkError.message);
    if (allowed !== true) return json({ error: "not_an_approver" }, 403);

    const a = await activeUser(supabase, approverId);
    if (!a) return json({ error: "not_an_approver" }, 403);
    const approver: Person = {
      userId: approverId,
      name: (a.name as string | null)?.trim() || "your approver",
      email: (a.email as string | null)?.trim() || null,
    };

    const { error: saveError } = await supabase
      .from("e2ee_approval_requests")
      .upsert({
        user_id: memberId,
        firm_id: w.firmId,
        public_key: w.publicKey,
        approver_id: approverId,
        requested_at: new Date().toISOString(),
      }, { onConflict: "user_id" });
    if (saveError) throw new Error("save: " + saveError.message);

    const r = await tell(supabase, supabaseUrl, serviceKey, memberId, w, approver);
    console.log("[e2ee-approval-email] " + JSON.stringify({ ...r, member: memberId }));
    return json(r);
  } catch (e) {
    console.error("[e2ee-approval-email] " + String(e));
    return json({ error: "could not send" }, 500);
  }
});
