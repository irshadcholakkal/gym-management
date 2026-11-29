# Switch Supabase accounts or projects

If you only need to change who owns the current project, transfer it to the destination Supabase organization. The default project URL, API keys, and data stay with the project, so GymPro's `.env` and Vercel values normally stay the same. Review the transfer warnings, especially any changes to the Vercel integration. [Supabase ownership transfer](https://supabase.com/docs/guides/platform/project-transfer/transfer-ownership)

If you need a **new Supabase project**, follow the steps below. Changing the project URL and key switches the backend. It does not move existing members, payments, accounts, or photos.

## 1. Create the new project and choose a data path

1. In the new Supabase account or organization, create the project. Save its database password in a password manager. Open **Connect** or **Settings → API Keys** and copy the project URL, project reference, and **Publishable** key from the same project. [Supabase API keys](https://supabase.com/docs/guides/api/api-keys)
2. **Fresh start.** Run the commands below from the repository root using the account that has access to the new project. Check that the dry run targets the new project and lists the expected migrations before running the last command. [Supabase CLI remote database workflow](https://supabase.com/docs/guides/local-development/local-and-hosted-projects)

   ```powershell
   $ProjectRef = 'your-new-project-ref'
   npx --yes supabase login
   npx --yes supabase link --project-ref $ProjectRef
   npx --yes supabase db push "--remote=$ProjectRef" --dry-run
   npx --yes supabase db push "--remote=$ProjectRef" --yes
   ```

3. **Keep existing data.** Use the Supabase restore or CLI migration workflow with a fresh destination. Restore the database and Auth users, preserve migration history, and copy Storage objects separately with their original paths, including `member-photos` and `gym-profiles`. Review copied jobs before enabling them. Once restored, run the migration dry run against the new project and apply only pending migrations. If it lists migrations that already exist in the restored schema, reconcile migration history before deploying. Keep the old project available until you compare member and invoice counts, balances by currency, employee logins, and photo access. Time the final copy around a pause in writes to the old system. [Supabase migration options](https://supabase.com/docs/guides/platform/migrating-within-supabase) · [Storage objects](https://supabase.com/docs/guides/storage/management/download-objects)

The in-app **Download backup** ZIP is a per-gym export. Use the Supabase project-level workflow to carry over Auth users and restore a database.

## 2. Set up Authentication in the new project

1. In **Authentication → URL Configuration**, set **Site URL** to the production app origin, for example `https://gym-management-indol.vercel.app`. Add the production recovery URL `https://gym-management-indol.vercel.app/#/recovery`. For local testing add `http://localhost:8080/**`. Replace the production origin throughout this guide if your domain changes. [Supabase redirect URLs](https://supabase.com/docs/guides/auth/redirect-urls)
2. Enable the Email provider and email confirmation. Configure custom SMTP for production email delivery. In **Authentication → Email Templates**, paste the HTML from [invite.html](../../supabase/templates/invite.html) into **Invite user** and [recovery.html](../../supabase/templates/recovery.html) into **Reset password**. These templates use the configured Site URL, so emailed links open that origin. [Supabase SMTP](https://supabase.com/docs/guides/auth/auth-smtp) · [Email templates](https://supabase.com/docs/guides/auth/auth-email-templates)
3. In the project's Realtime settings, disable public channel access so GymPro continues using private gym channels.
4. On a fresh project, after the app is connected, create and confirm the owner account. Sign in and use **Set up your gym → Create gym workspace**. On a migrated project, sign in with the restored owner account.

## 3. Deploy Edge Functions and configure push if needed

In the new project's **Edge Functions → Secrets**, set the values below. Hosted Supabase supplies the project URL and built-in API key variables used by the functions. Keep database passwords, management access tokens, and server-side keys outside the Flutter and Vercel configuration. [Supabase Edge Function secrets](https://supabase.com/docs/guides/functions/secrets)

| Secret | Value |
| --- | --- |
| `APP_ORIGIN` | Production app origin, without a trailing slash |
| `VAPID_PUBLIC_KEY` | Public key from the browser push key pair, if using push |
| `VAPID_PRIVATE_KEY` | Matching private key, if using push |
| `VAPID_SUBJECT` | A monitored `mailto:` address, if using push |
| `REMINDER_JOB_SECRET` | A strong random value for the push delivery job |

If you need a new push key pair, run `npx --yes web-push generate-vapid-keys` in a private terminal and save both values in your password manager. Put only the public key in the app configuration. Use the same `REMINDER_JOB_SECRET` in Edge Functions and Vault.

```powershell
npx --yes supabase functions deploy invite-employee "--remote=$ProjectRef" --use-api
npx --yes supabase functions deploy employee-login "--remote=$ProjectRef" --use-api --no-verify-jwt
npx --yes supabase functions deploy process-reminders "--remote=$ProjectRef" --use-api --no-verify-jwt
npx --yes supabase functions deploy test-push "--remote=$ProjectRef" --use-api --no-verify-jwt
```

If using push, create two secrets in the new project's Vault. Set `gympro_project_url` to the new project URL and `gympro_reminder_job_secret` to the value of `REMINDER_JOB_SECRET`. Then run [deploy_jobs.sql](../../supabase/deploy_jobs.sql) in the new project's SQL Editor. After cutover, reconnect push on each device and run **Settings → Push notifications → Test notification**. [GymPro notification setup](../../docs/NOTIFICATIONS.md)

## 4. Test the new project locally

Fill in the Supabase block in the root `.env.local` file. Use this same block in `.env` when you want the default launcher and VS Code run configuration to use the new project.

```dotenv
SUPABASE_URL=https://your-new-project-ref.supabase.co
SUPABASE_PUBLISHABLE_KEY=sb_publishable_REPLACE_ME
AUTH_REDIRECT_URL=http://localhost:8080/#/recovery
# VAPID_PUBLIC_KEY=
```

The publishable key and URL must come from the same project. Replace the example key with the real **Publishable** key. Keep the existing `.env` values during testing. If Vercel generated a `VERCEL_OIDC_TOKEN` entry in `.env.local`, leave it alone. GymPro's configuration loader only copies the explicitly allowed public keys.

```powershell
.\tool\run_web.ps1 -EnvFile .env.local
```

Run from the repository root. The default command `.\tool\run_web.ps1` still uses `.env`. If you run on a port other than 8080, update the local redirect URL in the env file and the Supabase redirect allow-list to match. Test employee ID and username sign-in from the origin configured in `APP_ORIGIN`. Test invitation and recovery emails with the origin configured as the Supabase Site URL.

## 5. Change Vercel and verify the live app

Open the GymPro project in Vercel and go to **Settings → Environment Variables**. Update these entries for **Production**. Set Preview separately if it should use a different backend. [Vercel environment variables](https://vercel.com/docs/environment-variables/managing-environment-variables)

| Variable | Value |
| --- | --- |
| `SUPABASE_URL` | New Supabase project URL |
| `SUPABASE_PUBLISHABLE_KEY` | Publishable key from the new project |
| `AUTH_REDIRECT_URL` | Production URL with `/#/recovery` |
| `VAPID_PUBLIC_KEY` | Matching public push key, if enabled |

Keep the Vercel root at the repository root. [vercel.json](../../vercel.json) specifies the build command and `build/web` output. Redeploy **Production** after saving the variables. For a migrated workspace, sign in again and verify member counts, sample invoice balances, employee access, photos, reports, and **Settings → Download backup**. Accept the PWA update or reload the installed app to pick up the new build. Keep the old project and old Vercel values available until verification is complete. If you roll back, account for any writes already made on the new project before resuming production.

## Existing production Auth redirect record

The hosted Supabase project uses `https://gym-management-indol.vercel.app` as its Auth Site URL. Production email confirmation and password recovery destinations are in the redirect allow-list. Local development on port 8080 is allowed explicitly, but is not the default email destination.

The commands below document the original project and reference its existing project ID. For a new project, configure Auth as described above.

```powershell
npx supabase@latest config diff --project-ref npdwavyzkwkmyptcxawx --workdir deploy/production
npx supabase@latest config push --project-ref npdwavyzkwkmyptcxawx --workdir deploy/production --yes
```

The root `supabase/config.toml` is for local development and deliberately has a localhost Site URL. Do not push that development Auth configuration to production. The CLI leaves undeclared properties (including confirmation policy, email settings and MFA) unchanged when applying this scoped file.

Applied and checked on October 27, 2026. Both the default verification redirect and an explicitly requested production callback returned HTTP 303 to the production host when tested with an invalid dummy token. No real verification tokens were consumed and no emails were sent during this check.
