-- Membership pauses use a planned length taken from the pause allowance.
-- The allowance can be used in several pauses or all at once. Each pause
-- stores its planned resume date, so the new expiry is known when the pause
-- starts. Pauses resume on that date by themselves. A new RPC returns the
-- full history of a membership.

-- 1. An open pause counts its planned length rather than the days so far.
do $migration$
declare definition text; updated text;
begin
  definition := pg_get_functiondef('public.effective_subscription_end(uuid,uuid,date)'::regprocedure);
  updated := replace(definition, 'coalesce(resume_date,d)-start_date',
    'coalesce(resume_date,intended_resume_date,d)-start_date');
  if updated = definition then raise exception 'Cannot patch effective_subscription_end'; end if;
  execute updated;
end $migration$;

-- 2. Pause for p_days (0 means the whole remaining allowance). Resume never
-- goes past the planned date or the allowance, so a pause cannot get stuck.
do $migration$
declare
  definition text;
  edits text[][] := array[
    ['if used_days>=s.pause_allowance then raise exception ''Pause allowance exhausted''; end if;',
     'if used_days>=s.pause_allowance then raise exception ''Pause allowance exhausted''; end if; '
     || 'if p_days<=0 then p_days=s.pause_allowance-used_days; end if; '
     || 'if p_days>s.pause_allowance-used_days and not public.can_administer(p_gym) then '
     || 'raise exception ''This pause is longer than the % pause days left'', s.pause_allowance-used_days; end if;'],
    ['insert into public.subscription_pauses(gym_id,subscription_id,start_date,reason,actor_id) values(p_gym,s.id,p_date,p_reason,auth.uid());',
     'insert into public.subscription_pauses(gym_id,subscription_id,start_date,intended_resume_date,reason,actor_id) values(p_gym,s.id,p_date,p_date+p_days,p_reason,auth.uid());'],
    ['update public.subscriptions set status=''paused'' where id=s.id;',
     'if p_date+p_days<=today then '
     || 'update public.subscription_pauses set resume_date=p_date+p_days,updated_at=now(),version=version+1 where gym_id=p_gym and subscription_id=s.id and resume_date is null; '
     || 'update public.subscriptions set status=case when public.effective_subscription_end(p_gym,s.id,today)<=today then ''expired'' else ''active'' end where id=s.id; '
     || 'else update public.subscriptions set status=''paused'' where id=s.id; end if;'],
    ['if used_days+p_date-pause.start_date>s.pause_allowance and not public.can_administer(p_gym) then raise exception ''Pause allowance exceeded; administrator approval required''; end if;',
     'if pause.intended_resume_date is not null and p_date>pause.intended_resume_date then p_date=pause.intended_resume_date; end if; '
     || 'if used_days+p_date-pause.start_date>s.pause_allowance and not public.can_administer(p_gym) then p_date=pause.start_date+greatest(0,s.pause_allowance-used_days); end if;'],
    -- Change the length of the current pause (correct a mistake, or shorten
    -- or lengthen it within the allowance). p_days is the new total length.
    ['elsif p_action=''extend'' then',
     'elsif p_action=''edit_pause'' then '
     || 'if s.status<>''paused'' then raise exception ''Membership is not paused''; end if; '
     || 'select * into strict pause from public.subscription_pauses where gym_id=p_gym and subscription_id=s.id and resume_date is null for update; '
     || 'select coalesce(sum(resume_date-start_date),0)::int into used_days from public.subscription_pauses where gym_id=p_gym and subscription_id=s.id and resume_date is not null; '
     || 'if p_days<=0 then raise exception ''A pause must last at least 1 day''; end if; '
     || 'if p_days>s.pause_allowance-used_days and not public.can_administer(p_gym) then '
     || 'raise exception ''This pause is longer than the % pause days left'', s.pause_allowance-used_days; end if; '
     || 'if pause.start_date+p_days<=today then '
     || 'update public.subscription_pauses set intended_resume_date=pause.start_date+p_days,resume_date=pause.start_date+p_days,resumed_by=auth.uid(),updated_at=now(),version=version+1 where id=pause.id; '
     || 'update public.subscriptions set status=case when public.effective_subscription_end(p_gym,s.id,today)<=today then ''expired'' else ''active'' end where id=s.id; '
     || 'else update public.subscription_pauses set intended_resume_date=pause.start_date+p_days,updated_at=now(),version=version+1 where id=pause.id; end if; '
     || 'elsif p_action=''extend'' then']
  ];
  i int;
begin
  definition := pg_get_functiondef('public.transition_subscription(uuid,uuid,bigint,text,date,text,uuid,integer)'::regprocedure);
  for i in 1..array_length(edits,1) loop
    if position(edits[i][1] in definition)=0 then
      raise exception 'Cannot patch transition_subscription pause handling (step %)', i;
    end if;
    definition := replace(definition, edits[i][1], edits[i][2]);
  end loop;
  execute definition;
end $migration$;

-- 3. Resume pauses that reached their planned resume date.
create or replace function private.resume_finished_pauses() returns int
language plpgsql security definer set search_path='' as $$
declare r record; s public.subscriptions; today date; paused int; new_end date; resumed int := 0;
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
      status=case when s.status<>'paused' then s.status when new_end<=today then 'expired' else 'active' end,
      version=version+1, updated_at=now()
      where id=s.id;
    update public.notifications set superseded_at=now(),updated_at=now(),version=version+1
      where gym_id=r.gym_id and subscription_id=s.id and superseded_at is null;
    insert into public.audit_logs(gym_id,actor_id,action,record_id,before_data,after_data)
      values(r.gym_id,null,'subscription:resume',s.id,to_jsonb(s),
        jsonb_build_object('reason','Pause period ended','automatic',true,
          'record',(select to_jsonb(x) from public.subscriptions x where x.id=s.id)));
    resumed := resumed+1;
  end loop;
  return resumed;
end $$;
revoke all on function private.resume_finished_pauses() from public,anon,authenticated;

do $$ begin
  if exists(select 1 from pg_extension where extname='pg_cron') then
    perform cron.schedule('gympro-pause-resume-hourly','2 * * * *','select private.resume_finished_pauses()');
  end if;
end $$;

-- 4. Full membership history, oldest first.
create or replace function public.get_membership_history(p_gym uuid, p_subscription uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare s public.subscriptions; events jsonb; pauses jsonb;
begin
  if not private.section_enabled(p_gym,'memberships')
     or not private.has_role(p_gym,array['owner','admin','manager','receptionist']::public.gym_role[]) then
    raise insufficient_privilege;
  end if;
  select * into strict s from public.subscriptions where gym_id=p_gym and id=p_subscription;

  select coalesce(jsonb_agg(e order by e->>'at'),'[]'::jsonb) into events from (
    select jsonb_build_object(
      'action','create','at',s.created_at,'date',s.start_date,
      'end_exclusive',s.original_end_exclusive,
      'extra_days',coalesce((s.package_snapshot->>'extra_days')::int,0),
      'package',s.package_snapshot->>'name',
      'actor',private.history_actor(p_gym,s.actor_id)) as e
    where not exists(select 1 from public.audit_logs a where a.gym_id=p_gym and a.record_id=s.id and a.action='subscription:create')
    union all
    select jsonb_build_object(
      'action',replace(a.action,'subscription:',''),'at',a.created_at,
      'reason',a.after_data->>'reason',
      'automatic',coalesce((a.after_data->>'automatic')::boolean,false),
      'before_end',a.before_data->>'end_exclusive',
      'after_end',coalesce(a.after_data->'record'->>'end_exclusive',a.after_data->'subscription'->>'end_exclusive'),
      'extension_days',coalesce((a.after_data->'record'->>'extension_days')::int,0)-coalesce((a.before_data->>'extension_days')::int,0),
      'actor',case when a.actor_id is null then 'Automatic' else private.history_actor(p_gym,a.actor_id) end)
    from public.audit_logs a
    where a.gym_id=p_gym and a.record_id=s.id and a.action like 'subscription:%'
  ) x;

  select coalesce(jsonb_agg(jsonb_build_object(
      'start_date',p.start_date,'resume_date',p.resume_date,
      'planned_resume_date',p.intended_resume_date,'reason',p.reason,
      'days',coalesce(p.resume_date,p.intended_resume_date)-p.start_date,
      'actor',private.history_actor(p_gym,p.actor_id)) order by p.start_date),'[]'::jsonb)
    into pauses from public.subscription_pauses p where p.gym_id=p_gym and p.subscription_id=s.id;

  return jsonb_build_object('events',events,'pauses',pauses,
    'pause_allowance',s.pause_allowance,
    'pause_used',(select coalesce(sum(greatest(0,coalesce(resume_date,intended_resume_date,(now() at time zone (select timezone from public.gyms where id=p_gym))::date)-start_date)),0)::int
      from public.subscription_pauses where gym_id=p_gym and subscription_id=s.id));
end $$;

create or replace function private.history_actor(p_gym uuid, p_user uuid) returns text
language sql stable security definer set search_path='' as $$
  select coalesce(
    (select e.full_name from public.employees e where e.gym_id=p_gym and e.user_id=p_user limit 1),
    (select initcap(gu.role::text) from public.gym_users gu where gu.gym_id=p_gym and gu.user_id=p_user limit 1),
    'Staff')
$$;
revoke all on function private.history_actor(uuid,uuid) from public,anon;
grant execute on function private.history_actor(uuid,uuid) to authenticated;

revoke all on function public.get_membership_history(uuid,uuid) from public,anon;
grant execute on function public.get_membership_history(uuid,uuid) to authenticated;
