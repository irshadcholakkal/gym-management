-- Extra days granted when a membership is created, e.g. a 2-month plan (60 days)
-- plus 10 extra days expires after 70 days. Stored in extension_days, the same
-- column "Add extra days" uses later, so the effective end stays
-- original_end_exclusive + pauses + extension_days.
create function public.create_subscription_extra_days(
  p_gym uuid,p_member uuid,p_package uuid,p_start date,p_operation uuid,
  p_discount_minor bigint default 0,p_discount_reason text default '',p_extra_days int default 0
) returns jsonb language plpgsql security definer set search_path='' as $$
declare s public.subscriptions; previous public.sync_operation_receipts; request_data jsonb; result_data jsonb;
begin
  if not private.section_enabled(p_gym,'memberships') then raise insufficient_privilege; end if;
  perform private.require_finance(p_gym);
  if p_extra_days is null or p_extra_days=0 then
    return public.create_subscription_discounted(p_gym,p_member,p_package,p_start,p_operation,p_discount_minor,p_discount_reason);
  end if;
  request_data=jsonb_build_object('member',p_member,'package',p_package,'start',p_start,
    'discount_minor',p_discount_minor,'discount_reason',trim(coalesce(p_discount_reason,'')),'extra_days',p_extra_days);
  select * into previous from public.sync_operation_receipts where id=p_operation;
  if found then
    if previous.gym_id<>p_gym or previous.user_id<>auth.uid() or previous.request<>request_data then
      raise exception 'Idempotency key reused with different membership details';
    end if;
    return previous.result;
  end if;
  if p_extra_days<0 or p_extra_days>3650 then raise exception 'Extra days must be between 0 and 3650'; end if;
  if not private.has_role(p_gym,array['owner','admin','manager']::public.gym_role[]) then
    raise insufficient_privilege using message='Only an owner, administrator or manager can add extra days';
  end if;

  result_data=public.create_subscription_discounted(p_gym,p_member,p_package,p_start,p_operation,p_discount_minor,p_discount_reason);
  update public.subscriptions set extension_days=extension_days+p_extra_days,
    end_exclusive=end_exclusive+p_extra_days,
    package_snapshot=package_snapshot||jsonb_build_object('extra_days',p_extra_days),
    updated_at=now(),version=version+1
    where gym_id=p_gym and id=(result_data->'subscription'->>'id')::uuid returning * into s;
  result_data=result_data||jsonb_build_object('subscription',to_jsonb(s));
  update public.sync_operation_receipts set request=request_data,result=result_data where id=p_operation;
  return result_data;
end $$;
revoke all on function public.create_subscription_extra_days(uuid,uuid,uuid,date,uuid,bigint,text,int) from public,anon;
grant execute on function public.create_subscription_extra_days(uuid,uuid,uuid,date,uuid,bigint,text,int) to authenticated;
