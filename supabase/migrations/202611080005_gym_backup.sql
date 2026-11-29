-- Export a consistent snapshot of one gym. The allowlist excludes platform
-- credentials, auth accounts, push subscriptions and internal sync records.
create function public.get_gym_backup(p_gym uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  table_name text;
  rows jsonb;
  gym jsonb;
  tables jsonb := '{}'::jsonb;
  files jsonb;
  exported_at timestamptz := statement_timestamp();
begin
  if not private.has_role(p_gym, array['owner']::public.gym_role[]) then
    raise exception 'Only the gym owner can download its backup.' using errcode = '42501';
  end if;

  select to_jsonb(g) into strict gym from public.gyms g where g.id = p_gym;
  foreach table_name in array array[
    'gym_branches', 'gym_users', 'role_permissions', 'employees', 'members',
    'membership_packages', 'subscriptions', 'subscription_pauses',
    'subscription_plan_changes', 'invoices', 'invoice_items', 'payments',
    'payment_allocations', 'payment_reversals', 'credit_adjustments',
    'member_credit_ledger', 'receipts', 'gym_settings', 'invoice_designs',
    'receipt_designs'
  ] loop
    execute format(
      'select coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) from public.%I t where t.gym_id = $1',
      table_name
    ) into rows using p_gym;
    tables := tables || jsonb_build_object(table_name, rows);
  end loop;

  select coalesce(jsonb_agg(jsonb_build_object('bucket', bucket, 'path', path)
      order by bucket, path), '[]'::jsonb)
  into files
  from (
    select 'member-photos' as bucket, m.profile_image as path
    from public.members m where m.gym_id = p_gym
    union
    select 'gym-profiles', e.profile_image from public.employees e where e.gym_id = p_gym
    union
    select 'gym-profiles', gym->>'logo_path'
  ) media
  where path is not null and split_part(path, '/', 1) = p_gym::text;

  return jsonb_build_object(
    'gym_id', p_gym,
    'exported_at', exported_at,
    'files', files,
    -- Send the snapshot as text to preserve exact PostgreSQL bigint values on web.
    'snapshot', jsonb_build_object(
      'format_version', 1, 'exported_at', exported_at, 'gym', gym,
      'tables', tables, 'files', files
    )::text
  );
end;
$$;

revoke all on function public.get_gym_backup(uuid) from public, anon, authenticated;
grant execute on function public.get_gym_backup(uuid) to authenticated;
