// Sends subscription emails to a firm's admin (the firm owner) only.
//
//   { "type": "purchase_success", "payment_history_id": "<uuid>" }
//       Called by razorpay-webhook after a payment is captured.
//   { "type": "expiry_sweep" }
//       Called daily by pg_cron. Finds firms whose firms.paid_upto_date is
//       before today (IST), i.e. the date has passed, and mails the admin
//       once per expiry date.
//
//   { "type": "trial_sweep" }
//       Called hourly by pg_cron. For firms on their 7-day free trial that
//       have not subscribed (paid_upto_date is null) mails the owner once when
//       24 hours or less are left, and once after the trial has ended.
//
//   { "type": "inactivity_sweep", "dry_run": false }
//       Called daily by pg_cron. A firm is inactive when NO user of the firm
//       has used the app for 90 days (see firm_last_activity()). Only firms
//       with no active paid subscription (expired, none, or Free) qualify.
//         - day >= 83 and no warning yet  -> warning mail to the admin
//         - day >= 90 and the warning is >= 7 days old -> firm deleted via
//           delete_firm_all (users, files and every row of the firm)
//       dry_run: true only reports what would be warned / deleted.
//
// Delivery goes through the project's existing `send_email` edge function
// (SMTP lives only there). This function is JWT-protected: callers send a
// normal bearer token (the webhook uses the service role key, pg_cron uses
// the public anon key). Callers cannot choose the recipient or the content.
//
// Idempotency: every mail first claims a unique (kind, ref) row in
// subscription_email_log. A duplicate event hits the unique key and is
// skipped; if sending fails the claim is released so a retry can send.

import { createClient } from "@supabase/supabase-js";

type Supabase = ReturnType<typeof createClient>;
type Row = Record<string, unknown>;

// Mail only for expiries from the last few days, so a missed cron run is
// recovered but old lapsed firms are never mailed out of the blue.
const SWEEP_LOOKBACK_DAYS = 7;

const DAY_MS = 86400000;
const INACTIVE_DELETE_AFTER_DAYS = 90;
const INACTIVE_WARN_DAYS_BEFORE = 7;
// Circuit breaker: never delete more than this many firms in one run.
const MAX_DELETIONS_PER_RUN = 5;

const jsonHeaders = { "Content-Type": "application/json" };

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: jsonHeaders });
}

function esc(v: unknown): string {
  return String(v ?? "").replace(/[&<>"']/g, (c) =>
    ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!
  );
}

// "2026-10-12" -> "12 Oct 2026"
function fmtDate(d: unknown): string {
  if (!d) return "-";
  const dt = new Date(String(d).slice(0, 10) + "T00:00:00Z");
  if (isNaN(dt.getTime())) return String(d);
  return dt.toLocaleDateString("en-GB", {
    day: "numeric",
    month: "short",
    year: "numeric",
    timeZone: "UTC",
  });
}

function fmtInr(n: unknown): string {
  return new Intl.NumberFormat("en-IN", {
    style: "currency",
    currency: "INR",
    minimumFractionDigits: 2,
  }).format(Number(n ?? 0));
}

// Today's date in IST as YYYY-MM-DD (paid_upto_date is a plain date).
function todayIst(offsetDays = 0): string {
  const ms = Date.now() + 5.5 * 3600 * 1000 + offsetDays * 86400 * 1000;
  return new Date(ms).toISOString().slice(0, 10);
}

// The admin is the firm owner. If the owner has no usable email, fall back to
// another admin of the same firm. Always a single recipient.
async function resolveAdmin(
  supabase: Supabase,
  firm: Row,
): Promise<{ email: string; name: string } | null> {
  const usable = (u: Row | null | undefined) =>
    u && typeof u.email === "string" && u.email.includes("@") ? u : null;

  if (firm.owner_id) {
    const { data } = await supabase
      .from("users")
      .select("name, email")
      .eq("firm_id", firm.id as string)
      .eq("user_id", firm.owner_id as string)
      .neq("row_deleted", true)
      .neq("terminated", true)
      .limit(1)
      .maybeSingle();
    const owner = usable(data as Row | null);
    if (owner) return { email: owner.email as string, name: String(owner.name ?? "") };
  }

  const { data: admins } = await supabase
    .from("users")
    .select("name, email")
    .eq("firm_id", firm.id as string)
    .eq("admin", true)
    .neq("row_deleted", true)
    .neq("terminated", true)
    .order("created_at", { ascending: true });
  for (const a of (admins ?? []) as Row[]) {
    if (usable(a)) return { email: a.email as string, name: String(a.name ?? "") };
  }
  return null;
}

async function getPlan(supabase: Supabase, id: unknown): Promise<Row | null> {
  if (!id) return null;
  const { data } = await supabase
    .from("subscriptions")
    .select("subscription_name, monthly_price_without_gst, yearly_price_without_gst")
    .eq("id", id as string)
    .maybeSingle();
  return (data as Row | null) ?? null;
}

// Returns true if this call won the claim, false if the mail was already sent.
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

function layout(title: string, body: string): string {
  return `<!doctype html><html><body style="margin:0;padding:24px;background:#f4f5f7;font-family:Arial,Helvetica,sans-serif;color:#1f2937;">
<div style="max-width:560px;margin:0 auto;background:#ffffff;border-radius:8px;padding:28px;">
<h2 style="margin:0 0 16px;font-size:20px;">${esc(title)}</h2>
${body}
<p style="margin:24px 0 0;font-size:12px;color:#6b7280;">This is an automated message from Avdok sent to the firm admin.</p>
</div></body></html>`;
}

function detailsTable(rows: [string, string][]): string {
  return `<table style="width:100%;border-collapse:collapse;margin:16px 0;font-size:14px;">${
    rows.map(([k, v]) =>
      `<tr><td style="padding:8px 0;color:#6b7280;border-bottom:1px solid #eef0f3;">${esc(k)}</td><td style="padding:8px 0;text-align:right;border-bottom:1px solid #eef0f3;">${esc(v)}</td></tr>`
    ).join("")
  }</table>`;
}

function greeting(name: string): string {
  return `<p style="margin:0 0 12px;">Hello${name ? " " + esc(name) : ""},</p>`;
}

function purchaseMail(
  admin: { name: string },
  firm: Row,
  plan: Row | null,
  ph: Row,
) {
  const planName = String(plan?.subscription_name ?? "your plan");
  const cycle = ph.billing_cycle === "yearly" ? "Yearly" : "Monthly";
  const rows: [string, string][] = [
    ["Firm", String(firm.firm_name ?? "-")],
    ["Plan", `${planName} (${cycle})`],
    ["Amount paid", fmtInr(ph.amount)],
    ["Valid from", fmtDate(ph.billing_start)],
    ["Valid until", fmtDate(ph.billing_end)],
  ];
  if (ph.razorpay_payment_id) rows.push(["Payment ID", String(ph.razorpay_payment_id)]);
  const html = layout(
    "Payment successful",
    `${greeting(admin.name)}
<p style="margin:0 0 8px;">We have received your payment. Your <b>${esc(planName)}</b> subscription for <b>${esc(firm.firm_name)}</b> is active.</p>
${detailsTable(rows)}
<p style="margin:0;">Thank you for choosing Avdok.</p>`,
  );
  const text = `Payment successful\n\nYour ${planName} (${cycle}) subscription for ${firm.firm_name} is active.\n` +
    rows.map(([k, v]) => `${k}: ${v}`).join("\n");
  return { subject: `Payment successful - ${planName} subscription active`, html, text };
}

function expiryMail(admin: { name: string }, firm: Row, plan: Row | null) {
  const planName = String(plan?.subscription_name ?? "subscription");
  const ended = fmtDate(firm.paid_upto_date);
  const html = layout(
    "Your subscription has ended",
    `${greeting(admin.name)}
<p style="margin:0 0 8px;">The <b>${esc(planName)}</b> subscription for <b>${esc(firm.firm_name)}</b> ended on <b>${esc(ended)}</b>.</p>
${detailsTable([
      ["Firm", String(firm.firm_name ?? "-")],
      ["Plan", planName],
      ["Ended on", ended],
    ])}
<p style="margin:0;">To continue using Avdok without interruption, please renew from <b>Settings &rarr; Subscription</b> in the app.</p>`,
  );
  const text = `Your subscription has ended\n\nThe ${planName} subscription for ${firm.firm_name} ended on ${ended}.\n` +
    `To continue using Avdok without interruption, renew from Settings > Subscription in the app.`;
  return { subject: `Your Avdok ${planName} subscription has ended`, html, text };
}

// "12 Oct 2026, 4:30 pm" in IST, for trial_ends_at (a timestamp).
function fmtIstDateTime(d: unknown): string {
  const dt = new Date(String(d ?? ""));
  if (isNaN(dt.getTime())) return "-";
  return dt.toLocaleString("en-GB", {
    day: "numeric",
    month: "short",
    year: "numeric",
    hour: "numeric",
    minute: "2-digit",
    hour12: true,
    timeZone: "Asia/Kolkata",
  }) + " IST";
}

function trialEndingMail(admin: { name: string }, firm: Row, plan: Row | null) {
  const planName = String(plan?.subscription_name ?? "your plan");
  const ends = fmtIstDateTime(firm.trial_ends_at);
  const html = layout(
    "Your free trial ends in 1 day",
    `${greeting(admin.name)}
<p style="margin:0 0 8px;">The 7-day free trial of the <b>${esc(planName)}</b> plan for <b>${esc(firm.firm_name)}</b> ends in about a day.</p>
${detailsTable([
      ["Firm", String(firm.firm_name ?? "-")],
      ["Trial plan", planName],
      ["Trial ends", ends],
    ])}
<p style="margin:0;">To keep using Avdok without interruption, subscribe to a plan from <b>Settings &rarr; Subscription</b> in the Avdok desktop app or on the web before the trial ends.</p>`,
  );
  const text = `Your free trial ends in 1 day\n\nThe 7-day free trial of the ${planName} plan for ${firm.firm_name} ends on ${ends}.\n` +
    `To keep using Avdok without interruption, subscribe to a plan from Settings > Subscription in the Avdok desktop app or on the web.`;
  return { subject: "Your Avdok free trial ends in 1 day", html, text };
}

function trialEndedMail(admin: { name: string }, firm: Row, plan: Row | null) {
  const planName = String(plan?.subscription_name ?? "your plan");
  const ended = fmtIstDateTime(firm.trial_ends_at);
  const html = layout(
    "Your free trial has ended",
    `${greeting(admin.name)}
<p style="margin:0 0 8px;">The 7-day free trial of the <b>${esc(planName)}</b> plan for <b>${esc(firm.firm_name)}</b> has ended.</p>
${detailsTable([
      ["Firm", String(firm.firm_name ?? "-")],
      ["Trial plan", planName],
      ["Ended on", ended],
    ])}
<p style="margin:0;">Your data is safe. To continue using Avdok, please subscribe to a plan from <b>Settings &rarr; Subscription</b> in the Avdok desktop app or on the web.</p>`,
  );
  const text = `Your free trial has ended\n\nThe 7-day free trial of the ${planName} plan for ${firm.firm_name} ended on ${ended}.\n` +
    `Your data is safe. To continue using Avdok, subscribe to a plan from Settings > Subscription in the Avdok desktop app or on the web.`;
  return { subject: "Your Avdok free trial has ended - subscribe to continue", html, text };
}

type Mail = { subject: string; html: string; text: string };

// Sends through the existing `send_email` function. skip_user_check is
// required: without it send_email refuses addresses that already have an
// account, and every admin does.
function inactivityWarningMail(
  admin: { name: string },
  firmName: string,
  lastActive: Date,
  inactiveDays: number,
  deleteOn: Date,
) {
  const last = fmtDate(lastActive.toISOString());
  const on = fmtDate(deleteOn.toISOString());
  const html = layout(
    "Your account will be deleted in 7 days",
    `${greeting(admin.name)}
<p style="margin:0 0 8px;">No one at <b>${esc(firmName)}</b> has used Avdok for <b>${inactiveDays} days</b>, and the firm has no active paid subscription.</p>
${detailsTable([
      ["Firm", firmName],
      ["Last activity", last],
      ["Scheduled deletion", on],
    ])}
<p style="margin:0 0 8px;"><b>On ${esc(on)} the firm, all of its users and all of its data (cases, invoices, documents and every other record) will be permanently deleted. This cannot be undone.</b></p>
<p style="margin:0;">To keep your account, simply log in and use Avdok before ${esc(on)} (or renew your subscription). Activity by any user of the firm is enough.</p>`,
  );
  const text = `Your account will be deleted in 7 days\n\nNo one at ${firmName} has used Avdok for ${inactiveDays} days, and the firm has no active paid subscription.\n` +
    `Last activity: ${last}\nScheduled deletion: ${on}\n\n` +
    `On ${on} the firm, all of its users and all of its data will be permanently deleted. This cannot be undone.\n` +
    `To keep your account, log in and use Avdok before ${on} (or renew your subscription).`;
  return { subject: "Action needed: your Avdok account will be deleted in 7 days", html, text };
}

function makeMailer(supabaseUrl: string, serviceKey: string) {
  return {
    async send(to: string, mail: Mail) {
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
        throw new Error(`send_email failed (${res.status}): ${out?.error ?? out?.message ?? "unknown"}`);
      }
    },
  };
}

type Mailer = ReturnType<typeof makeMailer>;

// Claim -> send -> release the claim if sending fails.
async function claimAndSend(
  supabase: Supabase,
  mailer: Mailer,
  kind: string,
  ref: string,
  firmId: string,
  to: string,
  mail: Mail,
): Promise<"sent" | "already_sent"> {
  if (!(await claim(supabase, kind, ref, firmId, to))) return "already_sent";
  try {
    await mailer.send(to, mail);
    return "sent";
  } catch (e) {
    await release(supabase, kind, ref);
    throw e;
  }
}

async function handlePurchase(
  supabase: Supabase,
  mailer: Mailer,
  paymentHistoryId: string,
): Promise<Response> {
  const { data: ph } = await supabase
    .from("payment_history")
    .select("id, firm_id, subscription_id, status, amount, billing_cycle, billing_start, billing_end, razorpay_payment_id")
    .eq("id", paymentHistoryId)
    .maybeSingle();
  if (!ph) return json({ ok: false, error: "payment_history not found" }, 404);
  if (ph.status !== "captured") return json({ ok: true, skipped: "not_captured" });
  if (!ph.firm_id) return json({ ok: true, skipped: "no_firm" });

  const { data: firm } = await supabase
    .from("firms")
    .select("id, firm_name, owner_id")
    .eq("id", ph.firm_id)
    .maybeSingle();
  if (!firm) return json({ ok: false, error: "firm not found" }, 404);

  const admin = await resolveAdmin(supabase, firm as Row);
  if (!admin) return json({ ok: true, skipped: "no_admin_email" });

  const plan = await getPlan(supabase, ph.subscription_id);
  const result = await claimAndSend(
    supabase,
    mailer,
    "purchase_success",
    ph.id as string,
    ph.firm_id as string,
    admin.email,
    purchaseMail(admin, firm as Row, plan, ph as Row),
  );
  return json({ ok: true, result });
}

async function handleExpirySweep(
  supabase: Supabase,
  mailer: Mailer,
): Promise<Response> {
  const today = todayIst();
  const earliest = todayIst(-SWEEP_LOOKBACK_DAYS);

  const { data: firms, error } = await supabase
    .from("firms")
    .select("id, firm_name, owner_id, paid_upto_date, subscription_id")
    .or("row_deleted.is.null,row_deleted.eq.false")
    .not("subscription_id", "is", null)
    .lt("paid_upto_date", today)
    .gte("paid_upto_date", earliest);
  if (error) return json({ ok: false, error: error.message }, 500);

  const summary = { checked: 0, sent: 0, already_sent: 0, skipped: 0, failed: 0 };
  for (const firm of (firms ?? []) as Row[]) {
    summary.checked++;
    try {
      const plan = await getPlan(supabase, firm.subscription_id);
      // Free plans never lapse into a paid state, nothing to renew.
      if (
        plan &&
        Number(plan.monthly_price_without_gst ?? 0) === 0 &&
        Number(plan.yearly_price_without_gst ?? 0) === 0
      ) {
        summary.skipped++;
        continue;
      }
      const admin = await resolveAdmin(supabase, firm);
      if (!admin) {
        summary.skipped++;
        continue;
      }
      const result = await claimAndSend(
        supabase,
        mailer,
        "subscription_expired",
        `${firm.id}:${firm.paid_upto_date}`,
        firm.id as string,
        admin.email,
        expiryMail(admin, firm, plan),
      );
      if (result === "sent") summary.sent++;
      else summary.already_sent++;
    } catch (e) {
      summary.failed++;
      console.error(`[send-subscription-email] expiry failed firm=${firm.id}: ${e}`);
    }
  }
  console.log("[send-subscription-email] expiry_sweep " + JSON.stringify(summary));
  return json({ ok: true, ...summary });
}

async function handleTrialSweep(
  supabase: Supabase,
  mailer: Mailer,
): Promise<Response> {
  const now = Date.now();
  const earliest = new Date(now - SWEEP_LOOKBACK_DAYS * DAY_MS).toISOString();
  const warnBefore = new Date(now + DAY_MS).toISOString();

  // Never paid (paid_upto_date null), trial ending within a day or ended in
  // the last few days. A firm that subscribes gets a paid_upto_date and drops
  // out of this list, so it is never told its trial ended.
  const { data: firms, error } = await supabase
    .from("firms")
    .select("id, firm_name, owner_id, subscription_id, trial_ends_at")
    .or("row_deleted.is.null,row_deleted.eq.false")
    .is("paid_upto_date", null)
    .not("trial_ends_at", "is", null)
    .gte("trial_ends_at", earliest)
    .lte("trial_ends_at", warnBefore);
  if (error) return json({ ok: false, error: error.message }, 500);

  const summary = { checked: 0, sent: 0, already_sent: 0, skipped: 0, failed: 0 };
  for (const firm of (firms ?? []) as Row[]) {
    summary.checked++;
    try {
      const ended = new Date(String(firm.trial_ends_at)).getTime() <= now;
      const admin = await resolveAdmin(supabase, firm);
      if (!admin) {
        summary.skipped++;
        continue;
      }
      const plan = await getPlan(supabase, firm.subscription_id);
      const result = await claimAndSend(
        supabase,
        mailer,
        ended ? "trial_ended" : "trial_ending",
        `${firm.id}:${firm.trial_ends_at}`,
        firm.id as string,
        admin.email,
        ended
          ? trialEndedMail(admin, firm, plan)
          : trialEndingMail(admin, firm, plan),
      );
      if (result === "sent") summary.sent++;
      else summary.already_sent++;
    } catch (e) {
      summary.failed++;
      console.error(`[send-subscription-email] trial failed firm=${firm.id}: ${e}`);
    }
  }
  console.log("[send-subscription-email] trial_sweep " + JSON.stringify(summary));
  return json({ ok: true, ...summary });
}

async function handleInactivitySweep(
  supabase: Supabase,
  mailer: Mailer,
  supabaseUrl: string,
  serviceKey: string,
  dryRun: boolean,
): Promise<Response> {
  const { data, error } = await supabase.rpc("firm_last_activity");
  if (error) return json({ ok: false, error: error.message }, 500);

  const today = todayIst();
  const now = Date.now();
  const summary = {
    dry_run: dryRun,
    checked: 0,
    warned: 0,
    deleted: 0,
    skipped: 0,
    failed: 0,
    would_warn: [] as string[],
    would_delete: [] as string[],
  };
  let deletions = 0;

  for (const c of (data ?? []) as Row[]) {
    summary.checked++;
    const firmId = c.firm_id as string;
    try {
      // Anything with an active paid plan is never touched. Free plans never
      // count as an active subscription.
      const paidActive = !c.is_free && c.paid_upto_date != null &&
        String(c.paid_upto_date) >= today;
      if (paidActive) {
        summary.skipped++;
        continue;
      }

      const lastActive = new Date(String(c.last_active));
      const inactiveDays = Math.floor((now - lastActive.getTime()) / DAY_MS);
      if (inactiveDays < INACTIVE_DELETE_AFTER_DAYS - INACTIVE_WARN_DAYS_BEFORE) {
        continue;
      }

      // One warning per inactivity period; the period ends as soon as any
      // user is active again (last_active changes, so the ref changes).
      const ref = `${firmId}:${lastActive.toISOString().slice(0, 10)}`;
      const { data: warning } = await supabase
        .from("subscription_email_log")
        .select("created_at")
        .eq("kind", "inactivity_warning")
        .eq("ref", ref)
        .maybeSingle();
      const warnedAt = warning ? new Date(String(warning.created_at)).getTime() : null;
      const firm = { id: firmId, owner_id: c.owner_id };

      if (warnedAt === null) {
        // ── Warning (7 days before deletion) ──
        if (dryRun) {
          summary.would_warn.push(`${c.firm_name} (${inactiveDays}d)`);
          continue;
        }
        const admin = await resolveAdmin(supabase, firm);
        if (!admin) {
          summary.skipped++; // cannot warn, so never delete
          continue;
        }
        // Firms already past day 90 (e.g. subscription just lapsed) still get
        // the full 7 days from the warning.
        const deleteOn = new Date(Math.max(
          lastActive.getTime() + INACTIVE_DELETE_AFTER_DAYS * DAY_MS,
          now + INACTIVE_WARN_DAYS_BEFORE * DAY_MS,
        ));
        const result = await claimAndSend(
          supabase,
          mailer,
          "inactivity_warning",
          ref,
          firmId,
          admin.email,
          inactivityWarningMail(admin, String(c.firm_name ?? ""), lastActive, inactiveDays, deleteOn),
        );
        if (result === "sent") summary.warned++;
        continue;
      }

      // ── Deletion: 90 days inactive AND warned at least 7 days ago ──
      if (
        inactiveDays < INACTIVE_DELETE_AFTER_DAYS ||
        now - warnedAt < INACTIVE_WARN_DAYS_BEFORE * DAY_MS
      ) {
        continue;
      }
      if (!c.owner_id) {
        summary.skipped++;
        continue;
      }
      if (deletions >= MAX_DELETIONS_PER_RUN) {
        summary.skipped++; // picked up by tomorrow's run
        continue;
      }
      if (dryRun) {
        summary.would_delete.push(`${c.firm_name} (${inactiveDays}d)`);
        continue;
      }

      const admin = await resolveAdmin(supabase, firm);
      const res = await fetch(`${supabaseUrl}/functions/v1/delete_firm_all`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${serviceKey}`,
        },
        body: JSON.stringify({ firm_id: firmId, user_id: c.owner_id }),
      });
      const out = await res.json().catch(() => ({}));
      if (!res.ok || out?.success !== true) {
        throw new Error(`delete_firm_all failed (${res.status}): ${out?.error ?? "unknown"}`);
      }
      deletions++;
      summary.deleted++;
      await supabase.from("inactive_firm_deletion_log").insert({
        firm_id: firmId,
        firm_name: c.firm_name,
        admin_email: admin?.email ?? null,
        last_active: lastActive.toISOString(),
        warned_at: new Date(warnedAt).toISOString(),
        result: out,
      });
    } catch (e) {
      summary.failed++;
      console.error(`[send-subscription-email] inactivity failed firm=${firmId}: ${e}`);
    }
  }
  console.log("[send-subscription-email] inactivity_sweep " + JSON.stringify(summary));
  return json({ ok: true, ...summary });
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!supabaseUrl || !serviceKey) {
      return json({ error: "server misconfigured" }, 500);
    }

    const body = await req.json().catch(() => ({})) as {
      type?: string;
      payment_history_id?: string;
      dry_run?: boolean;
    };
    const supabase = createClient(supabaseUrl, serviceKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
    const mailer = makeMailer(supabaseUrl, serviceKey);

    if (body.type === "purchase_success") {
      if (!body.payment_history_id) {
        return json({ error: "payment_history_id required" }, 400);
      }
      return await handlePurchase(supabase, mailer, body.payment_history_id);
    }
    if (body.type === "expiry_sweep") {
      return await handleExpirySweep(supabase, mailer);
    }
    if (body.type === "trial_sweep") {
      return await handleTrialSweep(supabase, mailer);
    }
    if (body.type === "inactivity_sweep") {
      return await handleInactivitySweep(
        supabase,
        mailer,
        supabaseUrl,
        serviceKey,
        body.dry_run === true,
      );
    }
    return json({ error: "unknown type" }, 400);
  } catch (e) {
    console.error("[send-subscription-email] " + String(e));
    return json({ ok: false, error: String(e) }, 500);
  }
});
