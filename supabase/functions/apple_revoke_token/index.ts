// apple_revoke_token
//
// Revokes a user's Sign in with Apple grant, as App Store guideline 5.1.1(v)
// requires when an account that signed in with Apple is deleted.
//
// The app asks Apple for a FRESH authorization code on the device right before
// deleting the account (Sign in with Apple sheet) and posts it here. This
// function:
//   1. resolves the caller from the JWT,
//   2. exchanges the code for a refresh token at appleid.apple.com/auth/token,
//   3. checks the Apple user id in the returned id_token matches the caller's
//      Apple identity (so a code can only revoke the caller's own grant),
//   4. revokes the refresh token at appleid.apple.com/auth/revoke.
//
// Request body: { authorization_code: string }
// Response: { success: true } or { success: false, error }
//
// Required secrets (supabase secrets set ...):
//   APPLE_TEAM_ID      10-character Apple developer Team ID
//   APPLE_KEY_ID       Key ID of a "Sign in with Apple" key (.p8)
//   APPLE_PRIVATE_KEY  full contents of that .p8 file (PEM, BEGIN/END lines)
//   APPLE_CLIENT_ID    the app's bundle ID: com.avdok.artimsinfotech
// plus the platform-provided SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY.

import { createClient } from "@supabase/supabase-js";
import { importPKCS8, SignJWT } from "jose";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function fail(status: number, error: string): Response {
  return Response.json({ success: false, error }, {
    status,
    headers: corsHeaders,
  });
}

async function appleClientSecret(
  teamId: string,
  keyId: string,
  privateKey: string,
  clientId: string,
): Promise<string> {
  const key = await importPKCS8(privateKey.replace(/\\n/g, "\n"), "ES256");
  return await new SignJWT({})
    .setProtectedHeader({ alg: "ES256", kid: keyId })
    .setIssuer(teamId)
    .setIssuedAt()
    .setExpirationTime("5m")
    .setAudience("https://appleid.apple.com")
    .setSubject(clientId)
    .sign(key);
}

function jwtSub(idToken: string): string | null {
  try {
    const payload = idToken.split(".")[1]
      .replace(/-/g, "+")
      .replace(/_/g, "/");
    return JSON.parse(atob(payload)).sub ?? null;
  } catch {
    return null;
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") return fail(405, "method not allowed, use POST");

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    const teamId = Deno.env.get("APPLE_TEAM_ID");
    const keyId = Deno.env.get("APPLE_KEY_ID");
    const privateKey = Deno.env.get("APPLE_PRIVATE_KEY");
    const clientId = Deno.env.get("APPLE_CLIENT_ID");
    if (!supabaseUrl || !serviceKey) {
      return fail(500, "server misconfigured: missing SUPABASE env");
    }
    if (!teamId || !keyId || !privateKey || !clientId) {
      return fail(500, "server misconfigured: missing APPLE_* secrets");
    }

    const token = (req.headers.get("Authorization") ?? "")
      .replace(/^Bearer\s+/i, "")
      .trim();
    if (!token) return fail(401, "missing access token");

    const body = await req.json().catch(() => ({}));
    const code = typeof body?.authorization_code === "string"
      ? body.authorization_code.trim()
      : "";
    if (!code) return fail(400, "authorization_code is required");

    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false },
    });
    const { data: authData, error: authError } = await admin.auth.getUser(
      token,
    );
    const user = authData?.user;
    if (authError || !user) return fail(401, "invalid or expired session");

    const appleIdentity = (user.identities ?? []).find((i) =>
      i.provider === "apple"
    );
    if (!appleIdentity) {
      // Nothing to revoke: this account never used Sign in with Apple.
      return Response.json({ success: true, revoked: false }, {
        headers: corsHeaders,
      });
    }
    const appleSub = (appleIdentity.identity_data?.sub as string | undefined) ??
      appleIdentity.id;

    const clientSecret = await appleClientSecret(
      teamId,
      keyId,
      privateKey,
      clientId,
    );

    // 1. code -> refresh token
    const tokenRes = await fetch("https://appleid.apple.com/auth/token", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({
        client_id: clientId,
        client_secret: clientSecret,
        code,
        grant_type: "authorization_code",
      }),
    });
    const tokenJson = await tokenRes.json().catch(() => ({}));
    if (!tokenRes.ok || !tokenJson.refresh_token) {
      console.error("apple token exchange failed", tokenRes.status, tokenJson);
      return fail(502, "Apple did not accept the authorization code");
    }

    // 2. the grant must belong to this user
    const sub = typeof tokenJson.id_token === "string"
      ? jwtSub(tokenJson.id_token)
      : null;
    if (!sub || (appleSub && sub !== appleSub)) {
      return fail(403, "This Apple sign-in does not match your account");
    }

    // 3. revoke
    const revokeRes = await fetch("https://appleid.apple.com/auth/revoke", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({
        client_id: clientId,
        client_secret: clientSecret,
        token: tokenJson.refresh_token,
        token_type_hint: "refresh_token",
      }),
    });
    if (!revokeRes.ok) {
      console.error("apple revoke failed", revokeRes.status, await revokeRes.text());
      return fail(502, "Apple did not revoke the sign-in");
    }

    return Response.json({ success: true, revoked: true }, {
      headers: corsHeaders,
    });
  } catch (e) {
    console.error("apple_revoke_token unhandled error", e);
    return fail(500, String(e));
  }
});
