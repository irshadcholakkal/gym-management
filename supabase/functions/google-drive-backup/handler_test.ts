import assert from "node:assert/strict";
import { unzipSync } from "npm:fflate@0.8.2";
import { handleDriveBackup } from "./handler.ts";

Deno.test("scheduled job authenticates, uploads the gym ZIP and records completion", async () => {
  const settings = {
    APP_ORIGIN: "https://gym.example",
    SUPABASE_URL: "https://project.example",
    SUPABASE_SERVICE_ROLE_KEY: "test-service-key",
    GOOGLE_DRIVE_CLIENT_ID: "test-client",
    GOOGLE_DRIVE_CLIENT_SECRET: "test-secret",
    DRIVE_BACKUP_JOB_SECRET: "test-job",
    DRIVE_BACKUP_ENCRYPTION_KEY: btoa("\x00".repeat(32)),
  };
  const previous = Object.keys(settings).map((name) =>
    [name, Deno.env.get(name)] as const
  );
  const originalFetch = globalThis.fetch;
  const gym = "a0b1c2d3-aaaa-1111-2222-333344445555";
  const lease = "12345678-aaaa-1111-2222-333344445555";
  const snapshot = '{"snapshot_value":9007199254740993}';
  const encode = new TextEncoder();
  const zeros = new Uint8Array(12);
  const key = await crypto.subtle.importKey(
    "raw",
    new Uint8Array(32),
    "AES-GCM",
    false,
    ["encrypt"],
  );
  const cipher = await crypto.subtle.encrypt(
    {
      name: "AES-GCM",
      iv: zeros,
      additionalData: encode.encode(gym),
    },
    key,
    encode.encode("test-refresh"),
  );
  const encrypted = btoa("\x00".repeat(12)) + "." +
    btoa(String.fromCharCode(...new Uint8Array(cipher)));
  const updates: Record<string, unknown>[] = [];
  let uploads = 0;
  const job = (secret: string) =>
    new Request(
      "https://project.example/functions/v1/google-drive-backup",
      {
        method: "POST",
        headers: { Authorization: `Bearer ${secret}` },
        body: JSON.stringify({ action: "run" }),
      },
    );
  try {
    for (const [name, value] of Object.entries(settings)) {
      Deno.env.set(name, value);
    }
    globalThis.fetch = async (input, init) => {
      const request = new Request(input, init);
      const url = new URL(request.url);
      if (url.pathname.endsWith("/claim_drive_backup")) {
        return Response.json({
          gym_id: gym,
          lease_id: lease,
          pending_month: "2026-11-01",
          encrypted_token: encrypted,
          drive_file_id: null,
        });
      }
      if (url.pathname.endsWith("/get_scheduled_drive_backup")) {
        assert.deepEqual(await request.json(), { p_gym: gym, p_lease: lease });
        return Response.json({ snapshot, files: [] });
      }
      if (url.pathname.endsWith("/drive_backup_connections")) {
        assert.equal(url.searchParams.get("lease_id"), `eq.${lease}`);
        updates.push(await request.json());
        return Response.json({ gym_id: gym });
      }
      if (url.hostname === "oauth2.googleapis.com") {
        assert.equal(
          (await request.formData()).get("refresh_token"),
          "test-refresh",
        );
        return Response.json({ access_token: "test-access" });
      }
      if (url.pathname.endsWith("/generateIds")) {
        return Response.json({ ids: ["drive-file"] });
      }
      if (url.searchParams.get("uploadType") === "resumable") {
        const metadata = await request.json();
        assert.equal(metadata.name, "gympro-backup-2026-11.zip");
        assert.equal(metadata.id, "drive-file");
        return new Response(null, {
          headers: {
            location:
              "https://www.googleapis.com/upload/drive/v3/files?upload_id=test",
          },
        });
      }
      if (url.searchParams.get("upload_id") === "test") {
        assert.equal(request.method, "PUT");
        assert.equal(
          request.headers.get("Authorization"),
          "Bearer test-access",
        );
        const zip = unzipSync(new Uint8Array(await request.arrayBuffer()));
        assert.equal(
          new TextDecoder().decode(zip["gym-backup.json"]),
          snapshot,
        );
        uploads++;
        return Response.json({ id: "drive-file" });
      }
      throw new Error(`Unexpected request to ${url.pathname}`);
    };
    assert.equal((await handleDriveBackup(job("wrong-secret"))).status, 403);
    assert.equal(updates.length, 0);
    assert.equal((await handleDriveBackup(job("test-job"))).status, 200);
    assert.equal(uploads, 1);
    assert.equal(updates.at(-1)?.last_month, "2026-11-01");
    assert.equal(updates.at(-1)?.last_error, null);
  } finally {
    globalThis.fetch = originalFetch;
    for (const [name, previousValue] of previous) {
      if (previousValue === undefined) Deno.env.delete(name);
      else Deno.env.set(name, previousValue);
    }
  }
});
