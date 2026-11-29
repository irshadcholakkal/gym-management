# GymPro UAE

Flutter Web gym-management application with Supabase tenancy, a Drift SQLite cache, durable sync operations, subscription transactions, manual collections, and PDF receipts. No demo records or administrator keys are embedded in the client.

**Implementation status:** this is an integrated implementation in progress, not a completed production release of the entire specification. Local checks and backend PostgreSQL tests are available. Hosted Supabase Auth, invitations, Realtime, browser push delivery, and production deployment require a configured project and separate acceptance verification. See [implementation status](docs/IMPLEMENTATION_STATUS.md) for exact boundaries.

## Run

For the local `.env` workflow, set `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY`, then run `./tool/run_web.ps1`, or choose **GymPro UAE (Supabase from .env)** in VS Code and press F5. The prelaunch task regenerates ignored `config.local.json` using an explicit public-key allow-list. Never pass the original `.env` to Flutter or bundle it as an asset: it may contain server secrets. Legacy `SUPABASE_ANON_KEY` remains supported.

To test another Supabase project without changing `.env`, use `./tool/run_web.ps1 -EnvFile .env.local`. Follow the [Supabase account and project switch guide](deploy/production/README.md#switch-supabase-accounts-or-projects) for the database, Auth, Edge Functions, and Vercel setup.

Use the Flutter SDK's bundled Dart. This machine also has an older standalone Dart on PATH, which cannot run these native-asset dependencies.

```powershell
flutter pub get
flutter pub run build_runner build
Copy-Item config.example.json config.local.json
# Replace the public configuration values in config.local.json.
flutter run -d chrome --web-port 8080 --dart-define-from-file=config.local.json
```

Running without configuration displays an actionable setup page. It does not bypass authentication or seed artificial business data. Only public publishable/anon and VAPID public keys belong in Flutter's configuration. Service-role, VAPID private, and job secrets belong exclusively in Supabase's environment/Vault.

## Supabase setup

Employee access supports **Automatic** role defaults and **Manual** section selection when managing or inviting an employee. Apply `202611080007_employee_sections.sql` and redeploy the `invite-employee` Edge Function before deploying the client with section selection.

Gym owners can use **Settings → Download backup** to save a ZIP of their gym's synced records and referenced gym photos. Apply `202611080005_gym_backup.sql` before deploying the web build. Take the export each month and keep the ZIP in private, encrypted storage. This download is a gym data export. Keep separate Supabase project backups for disaster recovery, including Auth accounts and Storage objects.

Hosted email redirects are maintained separately in [deploy/production](deploy/production/README.md). Use that scoped configuration for production Auth URLs; the root Supabase configuration intentionally retains localhost for local development.

1. Install the Supabase CLI and Docker for local hosted-service testing, or link a development Supabase project.
2. Apply all files in `supabase/migrations` in lexical order (`supabase db reset` locally, or `supabase db push` against a linked development project).
3. Register an owner using Create account, confirm the email, and sign in. On **Set up your gym**, enter the gym name and choose **Create gym workspace**. The checked RPC creates a new tenant for the verified caller; it cannot grant access to someone else's gym. Operator-only bootstrap remains available through `select public.bootstrap_gym('OWNER_AUTH_UUID'::uuid, 'Your gym name');` if needed.
4. Configure Auth Site URL and redirect allow-list for the application's actual HTTPS URL and `/#/recovery` callback. Enable email signup and email confirmation for the Create account flow; configure production SMTP. Registration creates only an Auth account; tenant membership and roles must be assigned by an administrator. Local invitation email is inspected in Supabase's local mail UI.
5. Disable public Realtime channels in Supabase Realtime settings. The application subscribes to private `gym:<uuid>` channels; RLS permits only active tenant members to receive generic invalidations.
6. Deploy `invite-employee` and `process-reminders`. Set `APP_ORIGIN`, `REMINDER_JOB_SECRET`, `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, and `VAPID_SUBJECT` (a valid `mailto:` contact) in Edge secrets. Supabase supplies the server-side project/service-role environment.
7. Membership reminders (7/3/1 days, last day, and expired) run hourly when `pg_cron` is available. For push delivery, create the two named Vault secrets and execute [deploy_jobs.sql](supabase/deploy_jobs.sql). Keep the app open only for client synchronization; server reminder generation does not depend on an open browser. See [notification setup and verification](docs/NOTIFICATIONS.md).

Employee invitations use a server-side Auth administration call followed by a checked transactional gym attachment. If attachment fails after the email is sent, the function reports a reconciliation error and never deletes a potentially shared Auth identity. Creating a gym owner is a separate operator workflow.

## Build and host the PWA

### Vercel (Git deployment)

The root `vercel.json` configures Flutter rather than treating this repository as an already-built static site. Set **Root Directory** to the repository root and **Framework Preset** to **Other**. The checked-in build command is `node tool/vercel_build.mjs`; its output is `build/web`. The script downloads the pinned Flutter 3.47.2 SDK, resolves dependencies, builds the web application, and prepares the versioned offline worker. Do not set the root directory to `web` or `build/web`.

In Vercel **Settings â†’ Environment Variables**, add `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` for Production (and Preview if needed). Set `AUTH_REDIRECT_URL` to `https://gym-management-indol.vercel.app/#/recovery`; `VAPID_PUBLIC_KEY` is optional until push is configured. Then redeploy. Local `.env` and `config.local.json` are ignored and are not automatically available to Vercel builds. Server secret keys must never be compiled into Flutter; the build explicitly exports only public settings.

The deployment configuration serves the generated `index.html` for application routes, preserves real static assets, and sets revalidation headers for safe PWA updates. A missing asset with a filename extension still returns 404 instead of accidentally serving HTML as JavaScript/WASM. A Vercel `404 NOT_FOUND` at `/` occurs before Flutter runs; ensure the deployment build succeeded and is serving the configured output directory.

```powershell
./tool/build_web.ps1 -SupabaseUrl 'https://PROJECT.supabase.co' `
  -SupabaseAnonKey 'PUBLIC_KEY' -AuthRedirectUrl 'https://APP/#/recovery' `
  -VapidPublicKey 'PUBLIC_VAPID_KEY'
```

Host `build/web` over HTTPS. Serve `.wasm` as `application/wasm`; do not rewrite missing asset requests to HTML. Set `Cache-Control: no-cache` on HTML, the worker, bootstrap scripts, and the manifest. Do not add another Flutter service worker. The build script versions the custom worker and discovers bundled public assets, fonts, and shaders for offline precaching. It includes the local CanvasKit engine, Drift worker, and SQLite WASM; it never caches Supabase API responses. An update waits for the user to select the update button before activation.

`web/sqlite3.wasm` comes from the sqlite3.dart `sqlite3-3.8.0` release. `web/drift_worker.dart.js` is the worker distributed with Drift `2.35.3`. Update these together with their Dart dependencies and retest browser persistence. Original package licenses apply. Browser OPFS/IndexedDB availability varies; storage may be evicted. Synchronization resumes when the app runs, and is not guaranteed while it is closed. The current policy requires online authorization to unlock a restored session.

## Verification

```powershell
flutter analyze
flutter test
npm ci --prefix tool/database
npm test --prefix tool/database
flutter build web --pwa-strategy=none --no-web-resources-cdn --no-wasm-dry-run
node tool/prepare_web.mjs
npm ci --prefix tool/browser
npm test --prefix tool/browser
```

The database suite executes migrations and RPCs in PostgreSQL WASM (PGlite), with minimal Auth/Storage/Realtime adapters. It validates real PostgreSQL constraints, roles, RLS, transactions, and idempotency, but cannot validate the hosted services themselves. Browser smoke checks use installed Chrome; they cover the unauthenticated setup shell and offline precaching. They do not imply that all 20 requested end-to-end scenarios passed.

## Member profile photos

Open a member?s details and choose **Add profile photo** or **Change profile photo**. JPEG, PNG and WebP inputs are optimized before upload to a metadata-free JPEG, at most 512 pixels on the longest side and 150 KiB. Photos use the private `member-photos` bucket and short-lived signed URLs. Only staff with member-edit permission can upload; members must be synced first. Replacing a photo attempts to remove the previous unreferenced file. Uploads require connectivity.

## Code map and invariants

Membership creation and the dedicated **Renew membership** action support an optional **Special discount** amount and required reason for owners, admins and managers. Discounts apply to the membership price before tax, not the enrollment fee; the original package price remains in the snapshot. Invoices/receipts preserve the discount, and **Discounts given this month** totals discounts granted on non-void invoices in the current Dubai calendar month. Resume paused memberships before scheduling a renewal. The schema change is in `202610280001_membership_discounts.sql`.

- `lib/core`: application/router, design system, scoped local database, optimistic repository, synchronization, durable server command identities, shared directory/detail/editor widgets.
- `lib/features/auth`: Supabase authentication repository, session Cubit, role access, login/reset/recovery forms.
- `lib/features/members`: generated Freezed/JSON member model.
- `lib/features/subscriptions`: calendar preview logic and protected operations repository; PostgreSQL is authoritative for transitions.
- `lib/features/payments`, `lib/features/receipts`: exact money helpers and final-receipt PDF rendering.
- `lib/features/dashboard`, `lib/features/notifications`: reactive collections chart and browser push adapter.
- `supabase/migrations`: tenant schema, RLS, subscription/invoice/payment operations, receipt snapshots, reminders, delivery claims, bootstrap.
- `supabase/functions`: trusted employee invitation and VAPID push delivery.

Memberships use exclusive end dates and calendar-aware PostgreSQL intervals. Pause ranges are half-open and cannot overlap. Payments and package charges use integer minor units and tenant transaction locks. A package update never changes a historical invoice. Collection retries reuse durable operation IDs, including across dialogs and refreshes. Server-only financial commands wait for authorization and are never silently converted into finalized offline payments. Receipt numbers and snapshots are issued inside the payment transaction; reversal voids the receipt while preserving the payment and allocations.

Delta cursors are durable. Every application write acquires the tenant advisory lock before allocating change-log cursors, so commit ordering cannot skip an earlier transaction. Future trusted write paths must follow the same invariant. Broadcasts are invalidation hints, not an event history. No table-write grants are issued to browser clients; mutations go through checked RPCs.

Local caches/outboxes are isolated by gym, authenticated user, and role. Offline member/package changes and outbox entries are atomic. Conflicts retain local data and require review; the interface can discard an uncommitted local record and fetch the server version. Financial confirmation commands cannot be changed into ordinary outbox retries. They retain their request identity until the server explicitly confirms them or definitively rejects the transaction.

Official reference APIs consulted: [Supabase Flutter](https://supabase.com/docs/reference/dart/introduction), [Drift Web](https://drift.simonbinder.eu/platforms/web/), [GoRouter](https://pub.dev/packages/go_router), [Flutter BLoC](https://pub.dev/packages/flutter_bloc), [Freezed](https://pub.dev/packages/freezed), [Realtime authorization](https://supabase.com/docs/guides/realtime/authorization), [printing](https://pub.dev/packages/printing), and [PGlite extensions](https://pglite.dev/extensions/).
# gym-management

### Push configuration troubleshooting

If enabling push reports an invalid application server key, set `VAPID_PUBLIC_KEY` to the base64url P-256 **public** key matching the private key in Supabase Edge secrets. The decoded public key must be 65 bytes and start with `0x04`; placeholders and private keys are rejected by the build scripts. Local `.env` changes do not update a deployed app: set the same public key in Vercel environment variables and redeploy. For local use, run `tool/run_web.ps1` to regenerate public configuration, or build with `flutter build web --dart-define-from-file=config.local.json` after running `tool/load_public_config.ps1`. Accept the app update/reload after deployment. Existing subscriptions using an older key are replaced when push is enabled again. In-app reminders continue working without push.

Run push configuration and subscription regression checks with `node --test tool/push_test.mjs`.

### Employee access and sign-in

Apply migration `202611010003_employee_access_login.sql` before deploying this client. Deploy both `employee-login` (JWT verification disabled in `supabase/config.toml` because it verifies credentials) and the updated `invite-employee` function. Both require the usual Supabase server environment; `APP_ORIGIN` must match the deployed web origin. Then deploy the web build.

In Team, invite an employee with a role, optional globally unique username, and custom options. Employees choose their password through the invitation email, then sign in using `EMP-<employee number>`, username, or email plus password. Password reset still uses their email. Existing employees receive a stable employee number automatically. Use Manage access on an employee to change their role, username and restrictions. Options can narrow the role's rights for member editing, financial operations, discounts and administration; they cannot grant rights beyond that role. Owner access is protected. Financial operations group member viewing, packages, memberships, payments and receipts. Assigned-member read access for trainers remains available.

Deploy the employee-access and invitation-repair migrations before `invite-employee` and `employee-login`. If an earlier invitation sent email but failed to assign access, an administrator can submit Add Team again with the same email and the intended role. The service reuses the invited account and assigns its employee membership. If password setup is unfinished, it sends a fresh setup email. Administrators can also use Team ? Send password setup email for an existing employee. Invited accounts without membership see a waiting-for-access message and cannot create a new gym. A repaired invitation opens its assigned employee gym even if the account previously created a separate workspace; existing workspaces are preserved.

Authorization is enforced by database policies and business RPCs. Access changes refresh in active clients within 30 seconds and immediately on app resume; cache scopes separate permission sets. New invitation permissions are assigned atomically with gym attachment. Alias resolution is service-only, returns no email to anonymous clients, checks active access and limits attempts per identifier. Validate with `flutter test` and `node tool/database/integration.mjs`. Hosted email/password authentication still requires a Supabase acceptance check after deployment.

### HTML receipt design

Apply `202611010004_receipt_design.sql` to enable gym-wide design storage. In Settings ? Receipt design ? Edit HTML design, edit HTML/CSS with the listed `{{placeholders}}`, preview a sample, and save. Restore default changes the editor; save to apply it. PWA receipt previews use the saved layout with finalized receipt snapshots and support Print / Save PDF and HTML download. Native app receipt PDFs retain their existing renderer. HTML previews disable scripts and remote resources; embed logos as raster data images. Existing receipt viewing falls back to the default layout when the optional design table is not deployed.

### Push status and test notification

Notifications and Settings show Push enabled only when this browser grants notifications, has a subscription, and the signed-in user has an enabled subscription for the current gym. Settings ? Push notifications ? Test notification sends a real push through the server to this device only. Deploy `test-push` with `supabase functions deploy test-push --no-verify-jwt` (the handler validates the session with Auth and uses caller RLS). Configure `APP_ORIGIN`, `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY` and `VAPID_SUBJECT` in Edge secrets, matching reminder delivery. No database migration is needed. Redeploy the web app to publish the new controls and service-worker test message.

Run `node --test tool/push_test.mjs`, `flutter test test/push_settings_test.dart` and `npx deno test --allow-env=ECE_KEYLOG supabase/functions/test-push/handler_test.ts`. Server tests mock delivery; a live device delivery test still requires the deployed function and notification permission.

Invitation and recovery email templates in supabase/templates link directly to password setup using Supabase TokenHash. Publish these templates in the hosted Auth settings together with the web client. The app verifies the single-use token only when Save password is submitted, then saves the employee’s chosen password and returns to sign-in. No generated passwords are emailed.
