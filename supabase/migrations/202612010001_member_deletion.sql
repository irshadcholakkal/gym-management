  -- Permanent removal of a member created by mistake or no longer needed.
  -- Members with any payment or credit history are refused: financial records
  -- must be retained, so those members should be archived instead.

  -- Let deletions of any synced kind reach other devices. A change-log row whose
  -- payload is {"deleted": true} and whose record no longer exists is sent as a
  -- deletion, so clients remove the cached copy.
  do $migration$
  declare definition text; updated text;
  begin
    definition := pg_get_functiondef('private.pull_authorized_changes(uuid,bigint)'::regprocedure);
    updated := replace(definition,
      'if row.kind=''members'' and payload is null then',
      'if row.kind<>''members'' and payload is null and row.payload->>''deleted''=''true'' then
        changes=changes||jsonb_build_array(jsonb_build_object(''kind'',row.kind,''record_id'',row.record_id,''deleted'',true));
      end if;
      if row.kind=''members'' and payload is null then');
    if updated = definition then raise exception 'Cannot install deletion sync hook'; end if;
    execute updated;
  end
  $migration$;

  create function public.delete_member(p_gym uuid,p_member uuid,p_expected bigint,p_operation uuid)
  returns jsonb language plpgsql security definer set search_path='' as $$
  declare m public.members; previous public.sync_operation_receipts; request jsonb; result jsonb;
    subs uuid[]; bills uuid[]; notes uuid[];
  begin
    if not private.section_enabled(p_gym,'members') then raise insufficient_privilege; end if;
    if not public.can_administer(p_gym) then raise insufficient_privilege; end if;
    perform private.lock_gym(p_gym);
    request=jsonb_build_object('member',p_member,'expected',p_expected);
    select * into previous from public.sync_operation_receipts where id=p_operation;
    if found then
      if previous.gym_id<>p_gym or previous.user_id<>auth.uid() or previous.request<>request then raise exception 'Idempotency key reused'; end if;
      return previous.result;
    end if;
    select * into m from public.members where gym_id=p_gym and id=p_member for update;
    if not found then raise exception 'Member not found'; end if;
    if m.version<>p_expected then raise exception using errcode='40001',message='This member changed on another device. Refresh and try again.'; end if;

    select coalesce(array_agg(id),'{}') into subs from public.subscriptions where gym_id=p_gym and member_id=p_member;
    select coalesce(array_agg(id),'{}') into bills from public.invoices where gym_id=p_gym and member_id=p_member;
    if exists(select 1 from public.payments where gym_id=p_gym and member_id=p_member)
      or exists(select 1 from public.member_credit_ledger where gym_id=p_gym and member_id=p_member)
      or exists(select 1 from public.invoices where gym_id=p_gym and id=any(bills) and (paid_minor>0 or credit_minor>0))
      or exists(select 1 from public.payment_allocations where gym_id=p_gym and invoice_id=any(bills)) then
      raise exception 'This member has payment history, so they cannot be deleted. Archive the member instead to keep financial records.';
    end if;

    select coalesce(array_agg(id),'{}') into notes from public.notifications where gym_id=p_gym and subscription_id=any(subs);
    delete from public.notification_deliveries where gym_id=p_gym and notification_id=any(notes);
    delete from public.notifications where gym_id=p_gym and id=any(notes);
    delete from public.credit_adjustments where gym_id=p_gym and invoice_id=any(bills);
    delete from public.invoice_items where gym_id=p_gym and invoice_id=any(bills);
    delete from public.invoices where gym_id=p_gym and id=any(bills);
    delete from public.subscription_pauses where gym_id=p_gym and subscription_id=any(subs);
    delete from public.subscription_plan_changes where gym_id=p_gym and subscription_id=any(subs);
    delete from public.subscriptions where gym_id=p_gym and id=any(subs);
    delete from public.members where gym_id=p_gym and id=p_member;

    insert into public.tenant_change_log(gym_id,kind,record_id,payload)
      select p_gym,'notifications',x,'{"deleted":true}'::jsonb from unnest(notes) x
      union all select p_gym,'invoices',x,'{"deleted":true}'::jsonb from unnest(bills) x
      union all select p_gym,'subscriptions',x,'{"deleted":true}'::jsonb from unnest(subs) x
      union all select p_gym,'members',p_member,'{"deleted":true}'::jsonb;
    insert into public.audit_logs(gym_id,actor_id,action,record_id,before_data,after_data)
      values(p_gym,auth.uid(),'members:delete',p_member,to_jsonb(m),
        jsonb_build_object('subscriptions',to_jsonb(subs),'invoices',to_jsonb(bills)));
    perform realtime.send(jsonb_build_object('invalidate',true),'changed','gym:'||p_gym::text,true);

    result=jsonb_build_object('member',p_member,'deleted',true);
    insert into public.sync_operation_receipts(id,gym_id,user_id,request,result) values(p_operation,p_gym,auth.uid(),request,result);
    return result;
  end $$;
  revoke all on function public.delete_member(uuid,uuid,bigint,uuid) from public,anon;
  grant execute on function public.delete_member(uuid,uuid,bigint,uuid) to authenticated;

  -- Photos of a deleted member are orphaned: the existing policies require the
  -- member row to exist. Gym administrators may read and remove those leftovers.
  create policy member_photo_orphan_read on storage.objects for select to authenticated using (
    bucket_id='member-photos'
    and exists(select 1 from public.gyms g where g.id::text=(storage.foldername(name))[1] and public.can_administer(g.id))
    and not exists(select 1 from public.members m where m.gym_id::text=(storage.foldername(name))[1] and m.id::text=(storage.foldername(name))[2])
  );
  create policy member_photo_orphan_delete on storage.objects for delete to authenticated using (
    bucket_id='member-photos'
    and exists(select 1 from public.gyms g where g.id::text=(storage.foldername(name))[1] and public.can_administer(g.id))
    and not exists(select 1 from public.members m where m.gym_id::text=(storage.foldername(name))[1] and m.id::text=(storage.foldername(name))[2])
  );
  