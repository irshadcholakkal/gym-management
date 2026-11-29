-- Section selections narrow existing role permissions.
create function private.employee_section_enabled(p_gym uuid, p_section text, p_user uuid default auth.uid())
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.gym_users g
    where g.gym_id = p_gym and g.user_id = p_user and g.active
      and (g.role = 'owner' or g.access_options->('section_' || p_section) is distinct from 'false'::jsonb)
  )
$$;
revoke all on function private.employee_section_enabled(uuid,text,uuid) from public,anon,authenticated;

create function private.section_enabled(p_gym uuid, p_section text)
returns boolean language sql stable security definer set search_path = '' as $$
  select private.employee_section_enabled(p_gym,p_section)
$$;
revoke all on function private.section_enabled(uuid,text) from public,anon;
grant execute on function private.section_enabled(uuid,text) to authenticated;

create policy employee_team_read on public.gym_users as restrictive
for select to authenticated using (
  user_id = auth.uid() or private.section_enabled(gym_id,'team')
);

create function private.valid_employee_option(p_key text)
returns boolean language sql immutable set search_path = '' as $$
  select p_key in ('edit_members','operations','discounts','administration',
    'section_overview','section_members','section_packages','section_memberships',
    'section_payments','section_receipts','section_reports','section_team',
    'section_notifications','section_sync','section_settings')
$$;
revoke all on function private.valid_employee_option(text) from public,anon,authenticated;

create function private.record_section(p_kind text) returns text
language sql immutable set search_path = '' as $$
  select case
    when p_kind = 'members' then 'members'
    when p_kind = 'membership_packages' then 'packages'
    when p_kind in ('subscriptions','subscription_pauses','subscription_plan_changes') then 'memberships'
    when p_kind in ('invoices','invoice_items','payments','payment_allocations',
      'credit_adjustments','payment_reversals','member_credit_ledger') then 'payments'
    when p_kind = 'receipts' then 'receipts'
    when p_kind = 'employees' then 'team'
    when p_kind = 'notifications' then 'notifications'
  end
$$;
revoke all on function private.record_section(text) from public,anon,authenticated;

do $migration$
declare
  target regprocedure;
  definition text;
  updated text;
  marker text;
  item text[];
  kind text;
begin
  -- Keep the existing RLS policies, including trainer assignment checks.
  foreach kind in array array['members','membership_packages','subscriptions',
    'subscription_pauses','subscription_plan_changes','invoices','invoice_items',
    'payments','payment_allocations','credit_adjustments','payment_reversals',
    'member_credit_ledger','receipts','employees','notifications'] loop
    execute format(
      'create policy employee_section_read on public.%I as restrictive for select to authenticated using (private.section_enabled(gym_id, %L))',
      kind, private.record_section(kind));
  end loop;

  foreach target in array array[
    'public.set_employee_access(uuid,uuid,public.gym_role,text,jsonb)'::regprocedure,
    'public.attach_invited_employee_access(uuid,uuid,uuid,text,text,public.gym_role,text,text,text,jsonb)'::regprocedure
  ] loop
    definition := pg_get_functiondef(target);
    updated := replace(definition,
      'key not in (''edit_members'',''operations'',''discounts'',''administration'')',
      'not private.valid_employee_option(key)');
    if updated = definition then raise exception 'Cannot update option validation for %', target; end if;
    execute updated;
  end loop;

  target := 'private.pull_authorized_changes(uuid,bigint)'::regprocedure;
  definition := pg_get_functiondef(target);
  updated := replace(definition, 'if payload is not null then changes=',
    'if payload is not null and private.section_enabled(p_gym, private.record_section(row.kind)) then changes=');
  if updated = definition then raise exception 'Cannot restrict synced payloads'; end if;
  execute updated;

  foreach item slice 1 in array array[
    ['public.create_subscription(uuid,uuid,uuid,date,uuid)','memberships'],
    ['public.create_subscription_discounted(uuid,uuid,uuid,date,uuid,bigint,text)','memberships'],
    ['public.effective_subscription_end(uuid,uuid,date)','memberships'],
    ['public.transition_subscription(uuid,uuid,bigint,text,date,text,uuid,integer)','memberships'],
    ['public.quote_plan_change(uuid,uuid,uuid)','memberships'],
    ['public.apply_plan_change(uuid,uuid,uuid,jsonb,text,uuid)','memberships'],
    ['public.change_package(uuid,uuid,bigint,uuid,text,text,uuid,bigint)','memberships'],
    ['public.set_membership_deleted(uuid,uuid,bigint,boolean,text,uuid)','memberships'],
    ['public.post_payment(uuid,uuid,bigint,text,text,uuid)','payments'],
    ['public.reverse_payment(uuid,uuid,text,text,uuid)','payments'],
    ['public.get_invoice_document(uuid,uuid)','payments'],
    ['public.member_invoice_payment_quote(uuid,uuid)','payments'],
    ['public.pay_member_invoices(uuid,uuid,jsonb,text,text,uuid)','payments'],
    ['public.get_date_range_report(uuid,date,date)','reports'],
    ['public.set_notification_read(uuid,uuid)','notifications'],
    ['public.register_push(uuid,text,jsonb)','notifications'],
    ['public.set_employee_access(uuid,uuid,public.gym_role,text,jsonb)','team'],
    ['public.deactivate_employee(uuid,uuid)','team'],
    ['public.save_receipt_design(uuid,text,bigint)','settings'],
    ['public.save_invoice_design(uuid,text,bigint)','settings'],
    ['public.set_member_photo(uuid,uuid,integer,text,uuid)','members']
  ] loop
    target := item[1]::regprocedure;
    definition := pg_get_functiondef(target);
    marker := E'\nbegin\n';
    updated := replace(definition, marker, marker || format(
      E'  if not private.section_enabled(p_gym,%L) then raise insufficient_privilege; end if;\n',
      item[2]));
    if updated = definition then raise exception 'Cannot restrict %', target; end if;
    execute updated;
  end loop;

  foreach target in array array[
    'public.find_invited_employee(uuid,uuid,text)'::regprocedure,
    'public.attach_invited_employee_access(uuid,uuid,uuid,text,text,public.gym_role,text,text,text,jsonb)'::regprocedure
  ] loop
    definition := pg_get_functiondef(target);
    marker := E'\nbegin\n';
    updated := replace(definition, marker,
      marker || E'  if not private.employee_section_enabled(p_gym,''team'',p_actor) then raise insufficient_privilege; end if;\n');
    if updated = definition then raise exception 'Cannot restrict %', target; end if;
    execute updated;
  end loop;

  target := 'public.apply_sync_operation(uuid,uuid,text,uuid,bigint,jsonb)'::regprocedure;
  definition := pg_get_functiondef(target);
  marker := E'\nbegin\n';
  updated := replace(definition, marker,
    marker || E'  if not private.section_enabled(p_gym,private.record_section(p_kind)) then raise insufficient_privilege; end if;\n');
  if updated = definition then raise exception 'Cannot restrict %', target; end if;
  execute updated;

  target := 'public.set_employee_access(uuid,uuid,public.gym_role,text,jsonb)'::regprocedure;
  definition := pg_get_functiondef(target);
  marker := E'\nbegin\n';
  updated := replace(definition, marker, marker ||
    E'  if p_user = auth.uid() then raise insufficient_privilege; end if;\n');
  if updated = definition then raise exception 'Cannot block self-authorization'; end if;
  execute updated;

  target := 'public.claim_push_deliveries()'::regprocedure;
  definition := pg_get_functiondef(target);
  marker := 'and gu.user_id=n.recipient_id and gu.active';
  updated := replace(definition, marker, marker ||
    ' and private.employee_section_enabled(n.gym_id,''notifications'',n.recipient_id)');
  if updated = definition then raise exception 'Cannot restrict push deliveries'; end if;
  execute updated;
end
$migration$;
