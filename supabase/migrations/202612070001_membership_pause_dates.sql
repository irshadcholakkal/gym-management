-- Pause dates:
--  * A pause may start in the past (recording a pause late) or in the future
--    (scheduled). Staff with membership access may do both; the pause
--    allowance still limits the length.
--  * A scheduled pause leaves the membership active until its start date.
--    The hourly job then marks it paused, and later resumes it.
--  * A pause can be resumed (or a scheduled one called off) on the day it
--    starts. That pause counts 0 days and the expiry returns to what it was.
--  * Only one pause can be open or scheduled at a time.

create or replace function public.transition_subscription(p_gym uuid,p_subscription uuid,p_expected bigint,p_action text,p_date date,p_reason text,p_operation uuid,p_days int default 0)
returns jsonb language plpgsql security definer set search_path='' as $$
declare s public.subscriptions; pause public.subscription_pauses; today date; used_days int; left_days int; current_end date; previous public.sync_operation_receipts; request jsonb; result jsonb;
begin
  if not private.section_enabled(p_gym,'memberships') then raise insufficient_privilege; end if;
  perform private.require_finance(p_gym);
  request=jsonb_build_object('subscription',p_subscription,'expected',p_expected,'action',p_action,'date',p_date,'reason',p_reason,'days',p_days);
  select * into previous from public.sync_operation_receipts where id=p_operation;
  if found then
    if previous.gym_id<>p_gym or previous.user_id<>auth.uid() or previous.request<>request then raise exception 'Idempotency key reused'; end if;
    return previous.result;
  end if;
  select * into strict s from public.subscriptions where gym_id=p_gym and id=p_subscription for update;
  if s.deleted_at is not null then raise exception 'Restore this deleted membership before making changes'; end if;
  if s.version<>p_expected then raise exception using errcode='40001',message='Membership changed; refresh before retrying'; end if;
  today=(now() at time zone (select timezone from public.gyms where id=p_gym))::date;
  if nullif(trim(p_reason),'') is null then raise exception 'A reason is required'; end if;
  select * into pause from public.subscription_pauses where gym_id=p_gym and subscription_id=s.id and resume_date is null for update;
  select coalesce(sum(resume_date-start_date),0)::int into used_days from public.subscription_pauses where gym_id=p_gym and subscription_id=s.id and resume_date is not null;
  left_days=greatest(0,s.pause_allowance-used_days);

  if p_action='pause' then
    if pause.id is not null then raise exception 'This membership already has a pause in progress or scheduled. Change or resume it first'; end if;
    if p_date is null or p_date<s.start_date then raise exception 'The pause cannot start before the membership starts'; end if;
    current_end=public.effective_subscription_end(p_gym,s.id,today);
    if p_date>=current_end then raise exception 'The membership has ended by this date'; end if;
    if not (s.status='active' or (s.status='expired' and p_date<today)) then raise exception 'Only active memberships can be paused'; end if;
    if left_days<=0 then raise exception 'Pause allowance exhausted'; end if;
    if p_days<=0 then p_days=left_days; end if;
    if p_days>left_days and not public.can_administer(p_gym) then
      raise exception 'This pause is longer than the % pause days left', left_days;
    end if;
    if p_date+p_days<=today then
      -- Recorded late and already over: store it finished straight away, so
      -- an open (unbounded) row never clashes with a later pause.
      insert into public.subscription_pauses(gym_id,subscription_id,start_date,intended_resume_date,resume_date,resumed_by,reason,actor_id)
        values(p_gym,s.id,p_date,p_date+p_days,p_date+p_days,auth.uid(),p_reason,auth.uid());
    else
      insert into public.subscription_pauses(gym_id,subscription_id,start_date,intended_resume_date,reason,actor_id)
        values(p_gym,s.id,p_date,p_date+p_days,p_reason,auth.uid());
    end if;
    if p_date+p_days<=today then
      update public.subscriptions set status=case when public.effective_subscription_end(p_gym,s.id,today)<=today then 'expired' else 'active' end where id=s.id;
    elsif p_date>today then
      -- Scheduled: the membership stays usable until the pause starts.
      update public.subscriptions set status='active' where id=s.id;
    else
      update public.subscriptions set status='paused' where id=s.id;
    end if;

  elsif p_action='resume' then
    if pause.id is null then raise exception 'Membership is not paused'; end if;
    if p_date is null then raise exception 'Choose a resume date'; end if;
    -- Resuming before the start (or on it) calls the pause off: 0 days.
    if p_date<pause.start_date then p_date=pause.start_date; end if;
    if p_date>today and p_date>pause.start_date then
      -- Scheduled resume: the pause stays on and ends by itself on p_date.
      if p_date-pause.start_date>left_days and not public.can_administer(p_gym) then
        raise exception 'This resume date makes the pause longer than the % pause days left', left_days;
      end if;
      update public.subscription_pauses set intended_resume_date=p_date,updated_at=now(),version=version+1 where id=pause.id;
      update public.subscriptions set status=case when pause.start_date>today then 'active' else 'paused' end where id=s.id;
    else
    if pause.intended_resume_date is not null and p_date>pause.intended_resume_date then p_date=pause.intended_resume_date; end if;
    if p_date-pause.start_date>left_days and not public.can_administer(p_gym) then p_date=pause.start_date+left_days; end if;
    update public.subscription_pauses set resume_date=p_date,resumed_by=auth.uid(),updated_at=now(),version=version+1 where id=pause.id;
    update public.subscriptions set status=case when public.effective_subscription_end(p_gym,s.id,today)<=today then 'expired' else 'active' end where id=s.id;
    end if;

  elsif p_action='edit_pause' then
    -- p_days is the new total length, counted from the pause start.
    if pause.id is null then raise exception 'Membership is not paused'; end if;
    if p_days<=0 then raise exception 'A pause must last at least 1 day'; end if;
    if p_days>left_days and not public.can_administer(p_gym) then
      raise exception 'This pause is longer than the % pause days left', left_days;
    end if;
    if pause.start_date+p_days<=today then
      update public.subscription_pauses set intended_resume_date=pause.start_date+p_days,resume_date=pause.start_date+p_days,resumed_by=auth.uid(),updated_at=now(),version=version+1 where id=pause.id;
      update public.subscriptions set status=case when public.effective_subscription_end(p_gym,s.id,today)<=today then 'expired' else 'active' end where id=s.id;
    else
      update public.subscription_pauses set intended_resume_date=pause.start_date+p_days,updated_at=now(),version=version+1 where id=pause.id;
      update public.subscriptions set status=case when pause.start_date>today then 'active' else 'paused' end where id=s.id;
    end if;

  elsif p_action='extend' then
    if p_date>today or p_date<s.start_date then raise exception 'Transition date is outside the allowed range'; end if;
    if not public.can_administer(p_gym) or p_days<=0 or s.status in ('cancelled','draft') then raise insufficient_privilege; end if;
    update public.subscriptions set extension_days=extension_days+p_days where id=s.id;

  elsif p_action='cancel' then
    if not public.can_administer(p_gym) then raise insufficient_privilege; end if;
    if s.status='cancelled' then raise exception 'Already cancelled'; end if;
    update public.subscriptions set status='cancelled' where id=s.id;

  else raise exception 'Unsupported transition'; end if;

  update public.subscriptions set end_exclusive=public.effective_subscription_end(p_gym,s.id,today),version=version+1,updated_at=now(),actor_id=auth.uid() where id=s.id returning to_jsonb(subscriptions.*) into result;
  update public.notifications set superseded_at=now(),updated_at=now(),version=version+1 where gym_id=p_gym and subscription_id=s.id and superseded_at is null;
  insert into public.audit_logs(gym_id,actor_id,action,record_id,before_data,after_data) values(p_gym,auth.uid(),'subscription:'||p_action,s.id,to_jsonb(s),jsonb_build_object('record',result,'reason',p_reason));
  insert into public.sync_operation_receipts(id,gym_id,user_id,request,result) values(p_operation,p_gym,auth.uid(),request,result);
  return result;
end $$;
revoke all on function public.transition_subscription(uuid,uuid,bigint,text,date,text,uuid,integer) from public,anon;
grant execute on function public.transition_subscription(uuid,uuid,bigint,text,date,text,uuid,integer) to authenticated;

-- The hourly job resumes pauses that reached their planned date (as before)
-- and now also starts scheduled pauses whose start date has arrived.
create or replace function private.resume_finished_pauses() returns int
language plpgsql security definer set search_path='' as $$
declare r record; s public.subscriptions; today date; paused int; new_end date; changed int := 0;
begin
  for r in
    select p.id as pause_id, p.gym_id, p.subscription_id, p.intended_resume_date, g.timezone
    from public.subscription_pauses p join public.gyms g on g.id=p.gym_id
    where p.resume_date is null and p.intended_resume_date is not null
      and p.intended_resume_date<=(now() at time zone g.timezone)::date
  loop
    today := (now() at time zone r.timezone)::date;
    select * into s from public.subscriptions where id=r.subscription_id for update;
    update public.subscription_pauses set resume_date=r.intended_resume_date,updated_at=now(),version=version+1 where id=r.pause_id;
    select coalesce(sum(greatest(0,coalesce(resume_date,intended_resume_date,today)-start_date)),0)::int into paused
      from public.subscription_pauses where gym_id=r.gym_id and subscription_id=r.subscription_id;
    new_end := s.original_end_exclusive+paused+s.extension_days;
    update public.subscriptions set end_exclusive=new_end,
      status=case when s.status not in ('paused','active') then s.status when new_end<=today then 'expired' else 'active' end,
      version=version+1, updated_at=now()
      where id=s.id;
    update public.notifications set superseded_at=now(),updated_at=now(),version=version+1
      where gym_id=r.gym_id and subscription_id=s.id and superseded_at is null;
    insert into public.audit_logs(gym_id,actor_id,action,record_id,before_data,after_data)
      values(r.gym_id,null,'subscription:resume',s.id,to_jsonb(s),
        jsonb_build_object('reason','Pause period ended','automatic',true,
          'record',(select to_jsonb(x) from public.subscriptions x where x.id=s.id)));
    changed := changed+1;
  end loop;

  for r in
    select p.subscription_id, p.gym_id
    from public.subscription_pauses p
    join public.gyms g on g.id=p.gym_id
    join public.subscriptions x on x.id=p.subscription_id
    where p.resume_date is null and x.status='active' and x.deleted_at is null
      and p.start_date<=(now() at time zone g.timezone)::date
  loop
    select * into s from public.subscriptions where id=r.subscription_id for update;
    update public.subscriptions set status='paused',version=version+1,updated_at=now() where id=s.id;
    update public.notifications set superseded_at=now(),updated_at=now(),version=version+1
      where gym_id=r.gym_id and subscription_id=s.id and superseded_at is null;
    insert into public.audit_logs(gym_id,actor_id,action,record_id,before_data,after_data)
      values(r.gym_id,null,'subscription:pause_start',s.id,to_jsonb(s),
        jsonb_build_object('reason','Scheduled pause started','automatic',true,
          'record',(select to_jsonb(x) from public.subscriptions x where x.id=s.id)));
    changed := changed+1;
  end loop;
  return changed;
end $$;
revoke all on function private.resume_finished_pauses() from public,anon,authenticated;
