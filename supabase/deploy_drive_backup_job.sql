-- Vault secrets: gympro_project_url and gympro_drive_backup_job_secret.
-- The latter must match DRIVE_BACKUP_JOB_SECRET in Edge Function secrets.
create extension if not exists pg_cron;
create extension if not exists pg_net;
select cron.schedule('gympro-drive-backup', '*/15 * * * *', $job$
  select net.http_post(
    url := rtrim((select decrypted_secret from vault.decrypted_secrets
      where name = 'gympro_project_url'), '/') || '/functions/v1/google-drive-backup',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' ||
      (select decrypted_secret from vault.decrypted_secrets where name = 'gympro_drive_backup_job_secret')),
    body := '{"action":"run"}'::jsonb,
    timeout_milliseconds := 120000
  );
$job$);
