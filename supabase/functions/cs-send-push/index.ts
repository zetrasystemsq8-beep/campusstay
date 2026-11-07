// Sends one notification to every phone of the person it is for, through Firebase Cloud Messaging.
// Called only by the database (a trigger on cs_notifications). Deploy with "Verify JWT" OFF;
// the x-push-secret header is what proves the call is genuine.
//
// Secrets this function needs (Supabase > Edge Functions > Secrets):
//   FCM_SERVICE_ACCOUNT   the whole JSON file downloaded from Firebase > Service accounts
//   PUSH_WEBHOOK_SECRET   a long random text; the same value is stored in cs_push_config.secret
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

const b64url = (data: ArrayBuffer | string) => {
  const bytes = typeof data === "string" ? new TextEncoder().encode(data) : new Uint8Array(data);
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
};

function pemToDer(pem: string): ArrayBuffer {
  const body = pem.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g, "");
  const raw = atob(body);
  const out = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
  return out.buffer;
}

let cached: { token: string; until: number } | null = null;

async function accessToken(sa: { client_email: string; private_key: string }): Promise<string> {
  if (cached && cached.until > Date.now() + 60_000) return cached.token;
  const now = Math.floor(Date.now() / 1000);
  const header = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claim = b64url(JSON.stringify({
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  }));
  const key = await crypto.subtle.importKey("pkcs8", pemToDer(sa.private_key), { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(`${header}.${claim}`));
  const assertion = `${header}.${claim}.${b64url(sig)}`;
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion }),
  });
  const data = await res.json();
  if (!res.ok || !data.access_token) throw new Error(`google_token_failed: ${res.status} ${data.error ?? ""} ${data.error_description ?? ""}`);
  cached = { token: data.access_token, until: Date.now() + (data.expires_in ?? 3600) * 1000 };
  return cached.token;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });
  const expected = Deno.env.get("PUSH_WEBHOOK_SECRET");
  if (!expected || req.headers.get("x-push-secret") !== expected) return json(401, { error: "unauthorized" });

  let notificationId: string;
  try {
    notificationId = (await req.json()).notification_id;
    if (!notificationId) throw new Error("missing");
  } catch {
    return json(400, { error: "bad_request" });
  }

  const saRaw = Deno.env.get("FCM_SERVICE_ACCOUNT");
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!saRaw || !url || !key) return json(500, { error: "not_configured" });

  let sa: { client_email: string; private_key: string; project_id: string };
  try {
    sa = JSON.parse(saRaw);
  } catch {
    return json(500, { error: "service_account_not_valid_json" });
  }

  const db = createClient(url, key, { auth: { persistSession: false } });
  const { data: n, error: nErr } = await db.from("cs_notifications").select("id,user_id,title,body,data").eq("id", notificationId).single();
  if (nErr || !n) return json(404, { error: "notification_not_found" });
  const { data: tokens, error: tErr } = await db.from("cs_device_tokens").select("id,token").eq("user_id", n.user_id);
  if (tErr) return json(500, { error: "tokens_failed", detail: tErr.message });
  if (!tokens || tokens.length === 0) return json(200, { sent: 0, note: "no_devices" });

  let bearer: string;
  try {
    bearer = await accessToken(sa);
  } catch (e) {
    return json(502, { error: "google_auth_failed", detail: String(e) });
  }

  // FCM data values must all be text.
  const data: Record<string, string> = { notification_id: n.id };
  for (const [k, v] of Object.entries((n.data ?? {}) as Record<string, unknown>)) data[k] = String(v);

  let sent = 0;
  const failures: string[] = [];
  const dead: string[] = [];
  for (const t of tokens) {
    const res = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
      method: "POST",
      headers: { Authorization: `Bearer ${bearer}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        message: { token: t.token, notification: { title: n.title, body: n.body ?? "" }, data, android: { priority: "HIGH" } },
      }),
    });
    if (res.ok) {
      sent++;
    } else {
      const err = await res.json().catch(() => ({}));
      const status = err?.error?.status ?? String(res.status);
      // These mean the phone no longer has the app (or the address is wrong): forget it.
      if (status === "NOT_FOUND" || status === "UNREGISTERED" || status === "INVALID_ARGUMENT") dead.push(t.id);
      failures.push(`${status}: ${err?.error?.message ?? ""}`);
    }
  }
  if (dead.length) await db.from("cs_device_tokens").delete().in("id", dead);
  return json(200, { sent, removed: dead.length, failures });
});
