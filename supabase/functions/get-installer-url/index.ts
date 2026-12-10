import { createClient } from "@supabase/supabase-js";

type Platform = "macos" | "windows";

const VALID_PLATFORMS: readonly Platform[] = ["macos", "windows"] as const;

function isPlatform(value: unknown): value is Platform {
  return typeof value === "string" &&
    (VALID_PLATFORMS as readonly string[]).includes(value);
}

Deno.serve(async (req) => {
  const corsHeaders = {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Headers":
      "authorization, x-client-info, apikey, content-type",
  };

  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const body = await req.json().catch(() => ({}));
    const { platform } = body;

    if (!isPlatform(platform)) {
      return Response.json(
        { error: "invalid platform, expected macos or windows" },
        { status: 400, headers: corsHeaders },
      );
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!supabaseUrl || !serviceKey) {
      return Response.json(
        { error: "server misconfigured" },
        { status: 500, headers: corsHeaders },
      );
    }

    const supabase = createClient(supabaseUrl, serviceKey);

    const column = platform === "macos"
      ? "macos_storage_path"
      : "windows_storage_path";

    const { data: row, error: rowError } = await supabase
      .from("app_versions")
      .select(column)
      .single();

    if (rowError || !row) {
      return Response.json(
        { error: "no installer configured" },
        { status: 404, headers: corsHeaders },
      );
    }

    const storagePath = (row as Record<string, string | null>)[column];
    if (!storagePath) {
      return Response.json(
        { error: "no installer configured for platform" },
        { status: 404, headers: corsHeaders },
      );
    }

    const { data, error: signedError } = await supabase.storage
      .from("releases")
      .createSignedUrl(storagePath, 600);

    if (signedError || !data) {
      return Response.json(
        { error: "failed to sign url", detail: signedError?.message },
        { status: 500, headers: corsHeaders },
      );
    }

    return Response.json(
      { url: data.signedUrl },
      { headers: corsHeaders },
    );
  } catch (e) {
    return Response.json(
      { error: String(e) },
      { status: 500, headers: corsHeaders },
    );
  }
});
