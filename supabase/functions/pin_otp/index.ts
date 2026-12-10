import nodemailer from "npm:nodemailer";
import { createClient } from "npm:@supabase/supabase-js";

// Emails the 6-digit code that confirms "set / change PIN" or "remove PIN"
// (see migration 20261207200000_server_side_pin.sql).
//
// The code is generated and stored (hashed) by public.issue_pin_otp, and
// checked by set_my_pin / remove_my_pin, so it never exists in the app before
// the user reads it from their inbox. It always goes to the signed-in
// account's own email address; the caller cannot choose the recipient.
//
// Body: { purpose: "set" | "remove", subject?: string, html: string }
//   html is the app's email template with the literal {{OTP}} where the code
//   goes. Replies { success: true } or { success: false, error, message,
//   retry_after_seconds? }.

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

function reply(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    headers: { ...corsHeaders, "Content-Type": "application/json" },
    status,
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const { purpose, subject, html } = await req.json();
    if (purpose !== "set" && purpose !== "remove") {
      return reply({ success: false, error: "INVALID_REQUEST", message: "Unknown purpose." }, 400);
    }
    if (typeof html !== "string" || !html.includes("{{OTP}}")) {
      return reply({ success: false, error: "INVALID_REQUEST", message: "Missing email template." }, 400);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const admin = createClient(supabaseUrl, supabaseServiceKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    const token = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
    const { data: auth, error: authErr } = await admin.auth.getUser(token);
    const email = auth?.user?.email?.trim();
    if (authErr || !auth?.user || !email) {
      return reply({ success: false, error: "UNAUTHORIZED", message: "Please sign in again." }, 401);
    }

    const { data: issued, error: issueErr } = await admin.rpc("issue_pin_otp", {
      p_user: auth.user.id,
      p_purpose: purpose,
    });
    if (issueErr) throw new Error(issueErr.message);
    if (!issued?.ok) {
      return reply({
        success: false,
        error: issued?.error ?? "OTP_FAILED",
        message: issued?.error === "OTP_TOO_SOON"
          ? "Please wait a few seconds before requesting another code."
          : "Could not create a verification code.",
        retry_after_seconds: issued?.retry_after_seconds,
      }, 429);
    }

    const host = Deno.env.get("SMTP_HOSTNAME");
    const port = parseInt(Deno.env.get("SMTP_PORT") || "587");
    const user = Deno.env.get("SMTP_USERNAME");
    const pass = Deno.env.get("SMTP_PASSWORD");
    const senderEmail = Deno.env.get("SMTP_SENDER_EMAIL");
    const senderName = Deno.env.get("SMTP_SENDER_NAME");
    if (!host || !user || !pass || !senderEmail) {
      throw new Error("Missing SMTP credentials in environment secrets");
    }

    const transporter = nodemailer.createTransport({
      host,
      port,
      secure: port === 465,
      auth: { user, pass },
    });
    const info = await transporter.sendMail({
      from: `"${senderName || "Avdok"}" <${senderEmail}>`,
      to: email,
      subject: typeof subject === "string" && subject.trim()
        ? subject.trim().slice(0, 200)
        : "Your Avdok verification code",
      html: html.split("{{OTP}}").join(String(issued.code)),
    });

    const accepted = (info.accepted ?? []).map(String);
    console.log("pin_otp sent", JSON.stringify({
      purpose,
      userId: auth.user.id,
      messageId: info.messageId,
      response: info.response,
      accepted: accepted.length,
    }));
    if (accepted.length === 0) {
      return reply({ success: false, error: "SMTP_REJECTED", message: info.response ?? "Email was not accepted." }, 400);
    }
    return reply({ success: true });
  } catch (error) {
    console.error("pin_otp failed", (error as Error).message);
    return reply({ success: false, error: "SERVER_ERROR", message: (error as Error).message }, 400);
  }
});
