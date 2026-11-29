import { createClient } from "npm:@supabase/supabase-js@2";
import { zipSync } from "npm:fflate@0.8.2";

const googleTokenUrl = "https://oauth2.googleapis.com/token";
const driveUrl = "https://www.googleapis.com/drive/v3";
const encode = new TextEncoder();
const maxBytes = 48 * 1024 * 1024;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function env(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new Error("Backup configuration is incomplete");
  return value;
}

function adminClient() {
  return createClient(env("SUPABASE_URL"), env("SUPABASE_SERVICE_ROLE_KEY"), {
    auth: { persistSession: false, autoRefreshToken: false },
  });
}
type Admin = ReturnType<typeof adminClient>;
type Claim = {
  gym_id: string;
  lease_id: string;
  encrypted_token: string;
  pending_month: string;
  drive_file_id: string | null;
};
type Backup = {
  snapshot: string;
  files: { bucket: string; path: string }[];
};
type GoogleToken = {
  access_token: string;
  refresh_token?: string;
  scope?: string;
};

class BackupFailure extends Error {}

const callbackUri = () =>
  `${env("SUPABASE_URL").replace(/\/$/, "")}/functions/v1/google-drive-backup`;
const base64 = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes));
const bytesFromBase64 = (value: string) =>
  Uint8Array.from(atob(value), (c) => c.charCodeAt(0));

async function encryptionKey() {
  const raw = bytesFromBase64(env("DRIVE_BACKUP_ENCRYPTION_KEY"));
  if (raw.byteLength !== 32) throw new Error("Invalid backup encryption key");
  return await crypto.subtle.importKey("raw", raw, "AES-GCM", false, [
    "encrypt",
    "decrypt",
  ]);
}

async function seal(token: string, gym: string) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const data = await crypto.subtle.encrypt(
    { name: "AES-GCM", iv, additionalData: encode.encode(gym) },
    await encryptionKey(),
    encode.encode(token),
  );
  return `${base64(iv)}.${base64(new Uint8Array(data))}`;
}

async function unseal(token: string, gym: string) {
  const [iv, cipher] = token.split(".");
  return new TextDecoder().decode(
    await crypto.subtle.decrypt(
      {
        name: "AES-GCM",
        iv: bytesFromBase64(iv),
        additionalData: encode.encode(gym),
      },
      await encryptionKey(),
      bytesFromBase64(cipher),
    ),
  );
}

async function googleToken(
  params: Record<string, string>,
): Promise<GoogleToken> {
  const response = await fetch(googleTokenUrl, {
    method: "POST",
    body: new URLSearchParams({
      client_id: env("GOOGLE_DRIVE_CLIENT_ID"),
      client_secret: env("GOOGLE_DRIVE_CLIENT_SECRET"),
      ...params,
    }),
    signal: AbortSignal.timeout(15_000),
  });
  const data = await response.json();
  if (!response.ok || typeof data.access_token !== "string") {
    if (data.error === "invalid_grant") {
      throw new BackupFailure(
        "Google Drive authorization expired. Reconnect your Google account.",
      );
    }
    throw new BackupFailure(
      "Google authorization failed. Try reconnecting Google Drive.",
    );
  }
  return data;
}

async function isOwner(admin: Admin, gym: string, user: string) {
  const { data, error } = await admin.from("gym_users").select("user_id")
    .eq("gym_id", gym).eq("user_id", user).eq("active", true).eq(
      "role",
      "owner",
    ).maybeSingle();
  if (error) throw error;
  return data !== null;
}

async function connectUrl(admin: Admin, gym: string, owner: string) {
  await encryptionKey();
  const clientId = env("GOOGLE_DRIVE_CLIENT_ID");
  env("GOOGLE_DRIVE_CLIENT_SECRET");
  const verifier = base64(crypto.getRandomValues(new Uint8Array(32)))
    .replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
  const challenge = base64(
    new Uint8Array(
      await crypto.subtle.digest("SHA-256", encode.encode(verifier)),
    ),
  )
    .replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
  const { error: cleanupError } = await admin.from("drive_backup_oauth_states")
    .delete().lt("expires_at", new Date().toISOString());
  if (cleanupError) throw cleanupError;
  const { data, error } = await admin.from("drive_backup_oauth_states")
    .upsert({
      id: crypto.randomUUID(),
      gym_id: gym,
      owner_id: owner,
      verifier,
      claimed: false,
      expires_at: new Date(Date.now() + 10 * 60_000).toISOString(),
    }, { onConflict: "gym_id" }).select("id").single();
  if (error) throw error;
  const url = new URL("https://accounts.google.com/o/oauth2/v2/auth");
  url.search = new URLSearchParams({
    client_id: clientId,
    redirect_uri: callbackUri(),
    response_type: "code",
    scope: "openid email https://www.googleapis.com/auth/drive.file",
    access_type: "offline",
    prompt: "consent select_account",
    state: data.id,
    code_challenge: challenge,
    code_challenge_method: "S256",
  }).toString();
  return url.toString();
}

async function callback(admin: Admin, url: URL, origin: string) {
  const state = url.searchParams.get("state");
  const code = url.searchParams.get("code");
  const returnTo = (result: string) =>
    new Response(null, {
      status: 303,
      headers: {
        location: `${origin}/#/settings?drive=${result}`,
        "Cache-Control": "no-store",
      },
    });
  try {
    if (!state || !uuid.test(state)) return returnTo("failed");
    const { data: attempt, error } = await admin.from(
      "drive_backup_oauth_states",
    )
      .update({ claimed: true }).eq("id", state).eq("claimed", false)
      .gt("expires_at", new Date().toISOString()).select().maybeSingle();
    if (
      error || !attempt || !code ||
      !await isOwner(admin, attempt.gym_id, attempt.owner_id)
    ) {
      return returnTo("failed");
    }
    const tokens = await googleToken({
      code,
      code_verifier: attempt.verifier,
      redirect_uri: callbackUri(),
      grant_type: "authorization_code",
    });
    if (
      !tokens.refresh_token ||
      (tokens.scope &&
        !tokens.scope.split(" ").includes(
          "https://www.googleapis.com/auth/drive.file",
        ))
    ) {
      return returnTo("failed");
    }
    const profileResponse = await fetch(
      "https://openidconnect.googleapis.com/v1/userinfo",
      {
        headers: { Authorization: `Bearer ${tokens.access_token}` },
        signal: AbortSignal.timeout(15_000),
      },
    );
    if (!profileResponse.ok) return returnTo("failed");
    const profile = await profileResponse.json();
    if (typeof profile.sub !== "string") return returnTo("failed");
    const { data: saved, error: saveError } = await admin.rpc(
      "finish_drive_backup_connection",
      {
        p_gym: attempt.gym_id,
        p_state: state,
        p_subject: profile.sub,
        p_encrypted_token: await seal(tokens.refresh_token, attempt.gym_id),
        p_email:
          profile.email_verified === true && typeof profile.email === "string"
            ? profile.email
            : null,
      },
    );
    if (saveError) throw saveError;
    return returnTo(saved ? "connected" : "failed");
  } catch {
    return returnTo("failed");
  }
}

async function archiveFor(admin: Admin, claim: Claim) {
  const { data, error } = await admin.rpc("get_scheduled_drive_backup", {
    p_gym: claim.gym_id,
    p_lease: claim.lease_id,
  });
  if (error || !data) {
    throw new BackupFailure(
      "Unable to read the gym backup. The job will retry.",
    );
  }
  const backup = data as Backup;
  const entries: Record<string, Uint8Array> = {
    "gym-backup.json": encode.encode(backup.snapshot),
  };
  let size = entries["gym-backup.json"].byteLength;
  for (const { bucket, path } of backup.files) {
    if (size > maxBytes) break;
    const parts = path.split("/");
    if (
      !["gym-profiles", "member-photos"].includes(bucket) ||
      parts.length < 2 || parts[0] !== claim.gym_id ||
      parts.some((part) =>
        !part || part === "." || part === ".." || /[\\:\x00]/.test(part)
      )
    ) {
      throw new BackupFailure(
        "A gym attachment path is invalid. Use Download backup and check the gym photos.",
      );
    }
    const { data: file, error: fileError } = await admin.storage.from(bucket)
      .download(path);
    if (fileError || !file) {
      throw new BackupFailure(
        "A gym photo could not be read. The job will retry.",
      );
    }
    size += file.size;
    if (size <= maxBytes) {
      entries[`files/${bucket}/${path}`] = new Uint8Array(
        await file.arrayBuffer(),
      );
    }
  }
  if (size > maxBytes) {
    throw new BackupFailure(
      "This gym exceeds the automatic backup size limit. Use Download backup in Settings.",
    );
  }
  return zipSync(entries, { level: 1 });
}

async function updateClaim(
  admin: Admin,
  claim: Claim,
  fields: Record<string, unknown>,
) {
  const { data, error } = await admin.from("drive_backup_connections")
    .update(fields).eq("gym_id", claim.gym_id).eq("lease_id", claim.lease_id)
    .select("gym_id").maybeSingle();
  if (error) throw error;
  return data !== null;
}

async function upload(admin: Admin, claim: Claim, accessToken: string) {
  const auth = { Authorization: `Bearer ${accessToken}` };
  let id = claim.drive_file_id;
  if (!id) {
    const response = await fetch(
      `${driveUrl}/files/generateIds?count=1&space=drive`,
      {
        headers: auth,
        signal: AbortSignal.timeout(15_000),
      },
    );
    if (!response.ok) {
      throw new BackupFailure(
        "Google Drive could not reserve a file. The job will retry.",
      );
    }
    const generated = await response.json();
    if (typeof generated.ids?.[0] !== "string") {
      throw new Error("Missing Drive file ID");
    }
    id = generated.ids[0] as string;
  }
  const fileId = id;
  if (!await updateClaim(admin, claim, { drive_file_id: fileId })) return;

  const finish = () =>
    updateClaim(admin, claim, {
      lease_id: null,
      last_month: claim.pending_month,
      last_success_at: new Date().toISOString(),
      last_error: null,
    });

  async function alreadyUploaded() {
    const saved = await fetch(
      `${driveUrl}/files/${
        encodeURIComponent(fileId)
      }?fields=appProperties,trashed`,
      { headers: auth, signal: AbortSignal.timeout(15_000) },
    );
    if (saved.status === 404) return false;
    const data = saved.ok ? await saved.json() : null;
    if (
      !data || data.trashed || data.appProperties?.gymproGym !== claim.gym_id ||
      data.appProperties?.gymproMonth !== claim.pending_month
    ) {
      throw new BackupFailure(
        "The Google Drive backup file could not be verified.",
      );
    }
    return true;
  }

  if (claim.drive_file_id && await alreadyUploaded()) {
    await finish();
    return;
  }
  const zip = await archiveFor(admin, claim);
  // Recheck the lease before upload in case the owner disconnected during packaging.
  if (!await updateClaim(admin, claim, { drive_file_id: fileId })) return;

  const metadata = {
    id: fileId,
    name: `gympro-backup-${claim.pending_month.slice(0, 7)}.zip`,
    mimeType: "application/zip",
    appProperties: {
      gymproGym: claim.gym_id,
      gymproMonth: claim.pending_month,
    },
  };
  const start = await fetch(
    "https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable",
    {
      method: "POST",
      headers: {
        ...auth,
        "Content-Type": "application/json; charset=UTF-8",
        "X-Upload-Content-Type": "application/zip",
        "X-Upload-Content-Length": String(zip.byteLength),
      },
      body: JSON.stringify(metadata),
      signal: AbortSignal.timeout(15_000),
    },
  );
  if (start.status === 409 && await alreadyUploaded()) {
    await finish();
    return;
  }
  const location = start.headers.get("location");
  const session = location ? new URL(location) : null;
  if (
    !start.ok || session?.origin !== "https://www.googleapis.com" ||
    session.pathname !== "/upload/drive/v3/files"
  ) {
    throw new BackupFailure(
      "Google Drive could not save the backup. Check storage space and account access.",
    );
  }
  if (!await updateClaim(admin, claim, { drive_file_id: fileId })) return;
  const response = await fetch(session, {
    method: "PUT",
    headers: { ...auth, "Content-Type": "application/zip" },
    body: new Uint8Array(zip),
    signal: AbortSignal.timeout(60_000),
  });
  if (!response.ok && !(response.status === 409 && await alreadyUploaded())) {
    throw new BackupFailure(
      "Google Drive could not finish the upload. The job will retry.",
    );
  }
  await finish();
}

async function run(admin: Admin) {
  const { data, error } = await admin.rpc("claim_drive_backup");
  if (error) throw error;
  if (!data) return;
  const claim = data as Claim;
  try {
    const tokens = await googleToken({
      refresh_token: await unseal(claim.encrypted_token, claim.gym_id),
      grant_type: "refresh_token",
    });
    await upload(admin, claim, tokens.access_token);
  } catch (failure) {
    await updateClaim(admin, claim, {
      lease_id: null,
      next_attempt_at: new Date(Date.now() + 60 * 60_000).toISOString(),
      last_error: failure instanceof BackupFailure
        ? failure.message
        : "The backup failed. The job will retry.",
    });
  }
}

export async function handleDriveBackup(request: Request): Promise<Response> {
  const origin = (Deno.env.get("APP_ORIGIN") ?? "").replace(/\/$/, "");
  const headers = {
    "Access-Control-Allow-Origin": origin,
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Access-Control-Allow-Headers":
      "authorization, apikey, content-type, x-client-info, x-supabase-api-version",
    "Cache-Control": "no-store",
  };
  const json = (body: unknown, status = 200) =>
    Response.json(body, { status, headers });
  if (request.method === "OPTIONS") return new Response(null, { headers });
  if (!origin) {
    return json({ error: "Google Drive backups are not configured." }, 503);
  }
  try {
    const admin = adminClient();
    if (request.method === "GET") {
      return await callback(admin, new URL(request.url), origin);
    }
    if (request.method !== "POST") {
      return json({ error: "Method not allowed." }, 405);
    }
    const auth = request.headers.get("Authorization");
    const body = await request.json().catch(() => null);
    if (!body || typeof body.action !== "string") {
      return json({ error: "Invalid request." }, 400);
    }
    if (body.action === "run") {
      const secret = Deno.env.get("DRIVE_BACKUP_JOB_SECRET");
      if (!secret || auth !== `Bearer ${secret}`) {
        return json({ error: "Access denied." }, 403);
      }
      await run(admin);
      return json({ ok: true });
    }
    if (!auth?.startsWith("Bearer ")) {
      return json({ error: "Sign in to continue." }, 401);
    }
    const { data: { user }, error: authError } = await admin.auth.getUser(
      auth.slice(7),
    );
    if (authError || !user) return json({ error: "Sign in to continue." }, 401);
    const gym = body.gym_id;
    if (
      typeof gym !== "string" || !uuid.test(gym) ||
      !await isOwner(admin, gym, user.id)
    ) {
      return json(
        { error: "Only the gym owner can manage Drive backups." },
        403,
      );
    }
    if (body.action === "connect") {
      return json({ url: await connectUrl(admin, gym, user.id) });
    }
    if (body.action === "disconnect") {
      const { error } = await admin.rpc("disconnect_drive_backup", {
        p_gym: gym,
        p_owner: user.id,
      });
      if (error) throw error;
      return json({ connected: false });
    }
    if (body.action === "status") {
      const { data, error } = await admin.from("drive_backup_connections")
        .select("email,last_success_at,last_error").eq("gym_id", gym)
        .maybeSingle();
      if (error) throw error;
      return json({ connected: data !== null, ...data });
    }
    return json({ error: "Invalid request." }, 400);
  } catch {
    return json({
      error:
        "Google Drive backups are unavailable. Check the server configuration and try again.",
    }, 503);
  }
}
