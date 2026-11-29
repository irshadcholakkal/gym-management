create table public.drive_backup_connections (
  gym_id uuid primary key references public.gyms(id) on delete cascade,
  owner_id uuid not null references auth.users(id) on delete cascade,
  encrypted_token text not null,
  google_subject text not null,
  email text,
  last_month date,
  last_success_at timestamptz,
  last_error text,
  next_attempt_at timestamptz not null default now(),
  lease_id uuid,
  pending_month date,
  drive_file_id text
);

create table public.drive_backup_oauth_states (
  id uuid primary key default gen_random_uuid(),
  gym_id uuid not null unique references public.gyms(id) on delete cascade,
  owner_id uuid not null references auth.users(id) on delete cascade,
  verifier text not null,
  claimed boolean not null default false,
  expires_at timestamptz not null default (now() + interval '10 minutes')
);

alter table public.drive_backup_connections enable row level security;
alter table public.drive_backup_oauth_states enable row level security;
revoke all on public.drive_backup_connections, public.drive_backup_oauth_states from public, anon, authenticated;
grant select, insert, update, delete on public.drive_backup_connections, public.drive_backup_oauth_states to service_role;

-- Both the manual download and scheduled job use the same snapshot body.
do $migration$
declare
  definition text;
  owner_guard text := $guard$  if not private.has_role(p_gym, array['owner']::public.gym_role[]) then
    raise exception 'Only the gym owner can download its backup.' using errcode = '42501';
  end if;$guard$;
begin
  definition := pg_get_functiondef('public.get_gym_backup(uuid)'::regprocedure);
  if strpos(definition, owner_guard) = 0 then
    raise exception 'Backup snapshot body has changed';
  end if;
  execute replace(replace(definition, 'FUNCTION public.get_gym_backup(', 'FUNCTION private.gym_backup_snapshot('),
    owner_guard, '');
end
$migration$;
revoke all on function private.gym_backup_snapshot(uuid) from public, anon, authenticated;

create or replace function public.get_gym_backup(p_gym uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.has_role(p_gym, array['owner']::public.gym_role[]) then
    raise insufficient_privilege;
  end if;
  return private.gym_backup_snapshot(p_gym);
end
$$;

create function public.claim_drive_backup() returns jsonb
language sql security definer set search_path = '' as $$
  with due as (
    select c.gym_id, date_trunc('month', now() at time zone g.timezone)::date as month
    from public.drive_backup_connections c
    join public.gyms g on g.id = c.gym_id
    join public.gym_users u on u.gym_id = c.gym_id and u.user_id = c.owner_id
      and u.role = 'owner' and u.active
    where c.next_attempt_at <= now()
      and (c.last_month is null or c.last_month < date_trunc('month', now() at time zone g.timezone)::date)
    order by c.next_attempt_at, c.gym_id
    limit 1 for update of c skip locked
  )
  update public.drive_backup_connections c
  set lease_id = gen_random_uuid(), next_attempt_at = now() + interval '15 minutes',
      drive_file_id = case when c.pending_month = due.month then c.drive_file_id end,
      pending_month = due.month
  from due where c.gym_id = due.gym_id
  returning to_jsonb(c)
$$;

create function public.get_scheduled_drive_backup(p_gym uuid, p_lease uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (
    select 1 from public.drive_backup_connections c join public.gym_users u
      on u.gym_id = c.gym_id and u.user_id = c.owner_id and u.role = 'owner' and u.active
    where c.gym_id = p_gym and c.lease_id = p_lease and c.next_attempt_at > now()
  ) then
    raise insufficient_privilege;
  end if;
  return private.gym_backup_snapshot(p_gym);
end
$$;
revoke all on function public.claim_drive_backup(), public.get_scheduled_drive_backup(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.claim_drive_backup(), public.get_scheduled_drive_backup(uuid, uuid) to service_role;

create function public.finish_drive_backup_connection(
  p_gym uuid, p_state uuid, p_encrypted_token text, p_subject text, p_email text
) returns boolean language plpgsql security definer set search_path = '' as $$
declare owner_user uuid;
begin
  perform private.lock_gym(p_gym);
  delete from public.drive_backup_oauth_states
  where gym_id = p_gym and id = p_state and claimed and expires_at > now()
  returning owner_id into owner_user;
  if owner_user is null or not exists (
    select 1 from public.gym_users where gym_id = p_gym and user_id = owner_user
      and role = 'owner' and active
  ) then return false; end if;

  insert into public.drive_backup_connections as c
    (gym_id, owner_id, encrypted_token, google_subject, email)
  values (p_gym, owner_user, p_encrypted_token, p_subject, p_email)
  on conflict (gym_id) do update
  set owner_id = excluded.owner_id, encrypted_token = excluded.encrypted_token,
      google_subject = excluded.google_subject, email = excluded.email,
      last_month = case when c.google_subject = excluded.google_subject then c.last_month end,
      last_success_at = case when c.google_subject = excluded.google_subject then c.last_success_at end,
      pending_month = case when c.google_subject = excluded.google_subject then c.pending_month end,
      drive_file_id = case when c.google_subject = excluded.google_subject then c.drive_file_id end,
      last_error = null, lease_id = null, next_attempt_at = now();
  return true;
end
$$;

create function public.disconnect_drive_backup(p_gym uuid, p_owner uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform private.lock_gym(p_gym);
  if not exists (
    select 1 from public.gym_users where gym_id = p_gym and user_id = p_owner
      and role = 'owner' and active
  ) then raise insufficient_privilege; end if;
  delete from public.drive_backup_oauth_states where gym_id = p_gym;
  delete from public.drive_backup_connections where gym_id = p_gym;
end
$$;
revoke all on function public.finish_drive_backup_connection(uuid,uuid,text,text,text),
  public.disconnect_drive_backup(uuid,uuid) from public, anon, authenticated;
grant execute on function public.finish_drive_backup_connection(uuid,uuid,text,text,text),
  public.disconnect_drive_backup(uuid,uuid) to service_role;
