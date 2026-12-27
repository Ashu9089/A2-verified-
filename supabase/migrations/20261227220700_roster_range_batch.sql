-- A scoped, bounded roster range save. One notice per changed employee, never one per date.
create or replace function public.inlist_v2_roster_batch(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype; o public.inlist_v2_organizations%rowtype; m public.inlist_v2_members%rowtype;
 r public.inlist_v2_rosters%rowtype; e text; dev boolean; advanced boolean; pub boolean; replace_existing boolean;
 first_date date; last_date date; d date; mid uuid; ids uuid[]; changed date[]; beforej jsonb; afterj jsonb;
 typ text; label text; place text; reason text; start_time time; end_time time; sa timestamptz; ea timestamptz;
 blocks jsonb; saved int:=0; skipped int:=0; notices int:=0; off boolean; cursor_id uuid;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified email required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 dev=coalesce((p_data->>'developer')::boolean,false);
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;
 if not found then raise exception 'Organization unavailable';end if;
 if dev then
  if not (coalesce(inlist_v2_private.is_verified_developer(),false) or coalesce(inlist_v2_private.regional_can(p_org,'roster'),false)) then raise exception 'Developer roster access denied';end if;
 else
  select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and enabled and not suspended;
  if not found or not 'roster'=any(o.features) or not inlist_v2_private.management_allowed(a,'roster') then raise exception 'Roster management permission required';end if;
 end if;
 advanced=dev or 'roster'=any(o.calendar_features);
 if p_action='targets' then
  cursor_id=nullif(p_data->>'after','')::uuid;
  return (select jsonb_build_object('rows',coalesce(jsonb_agg(jsonb_build_object('id',x.id,'employee_code',x.employee_code,'name',x.name,'department',x.department) order by x.id),'[]'::jsonb),'next',case when count(*)=200 then (array_agg(x.id order by x.id desc))[1] end)
   from (select t.id,t.employee_code,t.name,t.department from public.inlist_v2_members t
   where t.org_id=p_org and t.enabled and not t.suspended and t.role<>'owner'
   and (dev or inlist_v2_private.can_manage(a,t,'roster')) and (cursor_id is null or t.id>cursor_id)
   and (coalesce(p_data->>'department','')='' or t.department=p_data->>'department') order by t.id limit 200)x);
 end if;
 if p_action is distinct from 'save' or not coalesce((p_data->>'confirmed')::boolean,false) then raise exception 'Confirm the roster assignment';end if;
 if jsonb_typeof(p_data->'member_ids') is distinct from 'array' or jsonb_array_length(p_data->'member_ids') not between 1 and 5 then raise exception 'Select 1–5 employees per save batch';end if;
 ids=array(select distinct v::uuid from jsonb_array_elements_text(p_data->'member_ids') v order by v::uuid);
 if cardinality(ids)<>jsonb_array_length(p_data->'member_ids') then raise exception 'Duplicate employee';end if;
 first_date=(p_data->>'from')::date;last_date=(p_data->>'through')::date;
 if first_date is null or last_date is null or last_date<first_date or last_date-first_date>30 or last_date>(now() at time zone 'Asia/Kolkata')::date+366 then raise exception 'Select a valid range of at most 31 days';end if;
 if not dev and first_date<(now() at time zone 'Asia/Kolkata')::date-o.edit_days then raise exception 'Roster edit window ended';end if;
 typ=p_data->>'type';place=trim(coalesce(p_data->>'place',''));reason=trim(coalesce(p_data->>'reason',''));
 if coalesce(typ,'') not in ('morning','evening','night','general','other','off') or length(place)>150 then raise exception 'Select a valid shift and duty place';end if;
 if dev and length(reason)<3 then raise exception 'Audit reason required';end if;
 off=typ='off'; if off and not advanced then raise exception 'Advanced roster permission required for weekly off';end if;
 if advanced and not off and place='' then raise exception 'Duty place required';end if;
 if not off then
  start_time=(p_data->>'start')::time;end_time=(p_data->>'end')::time;
  if start_time is null or end_time is null or start_time=end_time or start_time>=time '24:00' or end_time>=time '24:00' then raise exception 'Choose distinct valid duty times';end if;
 end if;
 label=case typ when 'general' then 'General Shift' when 'off' then 'Weekly Off' else initcap(typ) end;
 pub=dev or coalesce((p_data->>'published')::boolean,true);replace_existing=coalesce((p_data->>'replace_existing')::boolean,false);
 perform pg_advisory_xact_lock(hashtextextended(p_org::text||':roster-import',0));
 foreach mid in array ids loop
  select * into m from public.inlist_v2_members where id=mid and org_id=p_org and enabled and not suspended and role<>'owner' for share;
  if not found or (not dev and not inlist_v2_private.can_manage(a,m,'roster')) then raise exception 'Employee outside your active roster scope';end if;
  changed='{}';
  for d in select first_date+i from generate_series(0,last_date-first_date)i loop
   if off then sa=d::timestamp at time zone 'Asia/Kolkata';ea=sa+interval '1 min';blocks='[]'::jsonb;
   else
    sa=(d+start_time) at time zone 'Asia/Kolkata';ea=(d+end_time+case when end_time<start_time then interval '1 day' else interval '0 day' end) at time zone 'Asia/Kolkata';
    blocks=case when advanced then jsonb_build_array(jsonb_build_object('type',typ,'name',label,'place',place,'start_at',sa,'end_at',ea)) else null end;
   end if;
   select * into r from public.inlist_v2_rosters where org_id=p_org and member_id=mid and work_date=d for update;
   beforej=case when found then to_jsonb(r) end;
   if beforej is not null then
    if not replace_existing or (r.start_at=sa and r.end_at=ea and r.shift_name=label and r.published=pub and r.is_weekly_off=off and r.shift_blocks is not distinct from blocks) then skipped=skipped+1;continue;end if;
    update public.inlist_v2_rosters set start_at=sa,end_at=ea,shift_name=label,published=pub,is_weekly_off=off,shift_blocks=blocks where id=r.id returning to_jsonb(inlist_v2_rosters) into afterj;
   else
    insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off,shift_blocks)
    values(p_org,mid,d,sa,ea,label,pub,off,blocks) on conflict(org_id,member_id,work_date) do nothing returning to_jsonb(inlist_v2_rosters) into afterj;
    if not found then skipped=skipped+1;continue;end if;
   end if;
   insert into inlist_v2_private.roster_import_audit(org_id,member_id,actor,duty_date,before_record,after_record) values(p_org,mid,auth.uid(),d,beforej,afterj);
   changed=array_append(changed,d);saved=saved+1;
  end loop;
  if pub and cardinality(changed)>0 then
   perform inlist_v2_private.workflow_roster_notice(p_org,mid,changed,case when dev then 'Roster updated by developer' else 'Roster updated' end);notices=notices+1;
  end if;
 end loop;
 insert into public.inlist_v2_audit(org_id,actor,action,details) values(p_org,auth.uid(),'roster_batch',jsonb_build_object('saved',saved,'skipped',skipped,'members',cardinality(ids),'from',first_date,'through',last_date,'published',pub,'replace_existing',replace_existing,'reason',case when dev then left(reason,1000) end));
 return jsonb_build_object('saved',saved,'skipped',skipped,'notified',notices);
end $$;
revoke all on function public.inlist_v2_roster_batch(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_roster_batch(uuid,text,jsonb) to authenticated;
-- Include a concise date interval and count at the top of every multi-date roster notice.
create or replace function inlist_v2_private.workflow_roster_notice(p_org uuid,p_member uuid,p_dates date[],p_title text)
returns void language plpgsql set search_path='' as $$
declare body text;first_date date;last_date date;n int;
begin
 select min(d),max(d),count(distinct d)::int into first_date,last_date,n from unnest(p_dates)d;
 body=concat('Updated by: ',inlist_v2_private.workflow_actor_label(p_org),E'\n','Updated at: ',inlist_v2_private.workflow_time(now()),E'\n',
 case when n>1 then concat('Roster update: ',to_char(first_date,'DD-MM-YYYY'),' to ',to_char(last_date,'DD-MM-YYYY'),' (',n,' updated duty dates)',E'\n') else '' end,
 E'\n','Published roster:',E'\n',inlist_v2_private.workflow_roster_text(p_org,p_member,p_dates));
 perform inlist_v2_private.notify_workflow(p_org,p_member,p_member,null,'self',p_title,body);
end $$;
revoke all on function inlist_v2_private.workflow_roster_notice(uuid,uuid,date[],text) from public,anon,authenticated;
