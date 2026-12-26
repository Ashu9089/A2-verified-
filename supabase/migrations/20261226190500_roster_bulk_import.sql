-- Atomic, scoped roster import. Each batch preserves prior rows in a private audit log.
create table if not exists inlist_v2_private.roster_import_audit(
 id bigint generated always as identity primary key, org_id uuid not null, member_id uuid not null,
 actor uuid not null, duty_date date not null, before_record jsonb, after_record jsonb not null, created_at timestamptz not null default now()
);
alter table inlist_v2_private.roster_import_audit enable row level security;
revoke all on inlist_v2_private.roster_import_audit from public,anon,authenticated;
create index if not exists inlist_roster_import_audit_org_idx on inlist_v2_private.roster_import_audit(org_id,member_id,created_at desc);

create or replace function inlist_v2_private.prepare_roster_import(p_org uuid,a public.inlist_v2_members,o public.inlist_v2_organizations,j jsonb)
returns jsonb language plpgsql stable set search_path='' as $$
declare m public.inlist_v2_members%rowtype;r public.inlist_v2_rosters%rowtype;
 d date; sa timestamptz; ea timestamptz; first_at timestamptz; end_at timestamptz;
 off boolean; blocks jsonb:='[]'; b jsonb; typ text; label text:=''; place text; title text; code text;
begin
 code=upper(trim(coalesce(j->>'employee_code','')));
 if length(code) not between 1 and 60 then raise exception 'Enter an exact employee ID';end if;
 select * into m from public.inlist_v2_members where org_id=p_org and employee_code=code and enabled and not suspended and role<>'owner';
 if not found or not inlist_v2_private.can_manage(a,m,'roster') then raise exception 'Employee ID not found in your roster scope';end if;
 d=(j->>'date')::date;
 if d is null or d<((now() at time zone 'Asia/Kolkata')::date-o.edit_days) or d>(now() at time zone 'Asia/Kolkata')::date+366 then raise exception 'Date outside allowed roster edit window';end if;
 off=coalesce((j->>'is_weekly_off')::boolean,false);
 if off then
  if coalesce(jsonb_array_length(j->'shift_blocks'),0)<>0 then raise exception 'Weekly off cannot contain a duty shift';end if;
  first_at=d::timestamp at time zone 'Asia/Kolkata';end_at=first_at+interval '1 minute';label='Weekly Off';
 else
  if jsonb_typeof(j->'shift_blocks') is distinct from 'array' or jsonb_array_length(j->'shift_blocks') not between 1 and 2 then raise exception 'Choose one or two shift blocks';end if;
  for b in select value from jsonb_array_elements(j->'shift_blocks') loop
   typ=b->>'type';place=trim(coalesce(b->>'place',''));sa=(b->>'start_at')::timestamptz;ea=(b->>'end_at')::timestamptz;
   if coalesce(typ,'') not in ('morning','evening','night','general','other') or length(place) not between 1 and 150 or sa is null or ea is null or ea<=sa then raise exception 'Invalid shift type, time or duty place';end if;
   if first_at is null then
    if (sa at time zone 'Asia/Kolkata')::date<>d then raise exception 'First shift must start on duty date';end if;
    first_at=sa;
   elsif sa<end_at then raise exception 'Double shifts cannot overlap';end if;
   end_at=ea;
   if end_at-first_at>interval '24 hours' then raise exception 'Duty schedule must fit in 24 hours';end if;
   title=case typ when 'morning' then 'Morning' when 'evening' then 'Evening' when 'night' then 'Night' when 'general' then 'General Shift' else 'Other' end;
   label=label||case when label='' then '' else ' + ' end||title;
   blocks=blocks||jsonb_build_array(jsonb_build_object('type',typ,'name',title,'place',place,'start_at',sa,'end_at',ea));
  end loop;
 end if;
 select * into r from public.inlist_v2_rosters where org_id=p_org and member_id=m.id and work_date=d;
 return jsonb_build_object('member_id',m.id,'name',m.name,'employee_code',m.employee_code,'department',m.department,'date',d,
  'start_at',first_at,'end_at',end_at,'shift_name',label,'is_weekly_off',off,'shift_blocks',blocks,
  'existing',r.id is not null,'version',case when r.id is not null then md5(to_jsonb(r)::text) end);
end $$;
revoke all on function inlist_v2_private.prepare_roster_import(uuid,public.inlist_v2_members,public.inlist_v2_organizations,jsonb) from public,anon,authenticated;

create or replace function public.inlist_v2_roster_import(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;r public.inlist_v2_rosters%rowtype;
 e text;j jsonb;v jsonb;rows jsonb:='[]';beforej jsonb;afterj jsonb;seen text[]:='{}';key text;
 v_published boolean;replace_existing boolean;mid uuid;d date;n int:=0;i int:=0;notified record;affected uuid[]:='{}';
begin
 perform inlist_v2_private.assert_workspace_available(p_org);
 e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified email required';end if;
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and enabled and not suspended and role in ('owner','admin','hr','incharge');
 if not found then raise exception 'Roster management permission required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;
 if not found or not 'roster'=any(o.features) or not 'roster'=any(o.calendar_features) or not inlist_v2_private.member_feature_allowed(a,'roster') or not inlist_v2_private.management_allowed(a,'roster') then raise exception 'Advanced roster management permission required';end if;
 if p_action='template' then
  return (select jsonb_build_object('rows',coalesce(jsonb_agg(jsonb_build_object('employee_code',x.employee_code,'name',x.name,'department',x.department) order by x.employee_code),'[]'::jsonb),'next',case when count(*)=200 then max(x.employee_code) end)
   from (select m.employee_code,m.name,m.department from public.inlist_v2_members m where m.org_id=p_org and m.enabled and not m.suspended and m.role<>'owner' and inlist_v2_private.can_manage(a,m,'roster') and m.employee_code>coalesce(p_data->>'after','')
   and (coalesce(p_data->>'department','')='' or m.department=p_data->>'department') order by m.employee_code limit 200)x);
 end if;
 if p_action is null or p_action not in ('preview','save') or jsonb_typeof(p_data->'rows') is distinct from 'array' or jsonb_array_length(p_data->'rows') not between 1 and (case when p_action='preview' then 500 else 200 end) then raise exception 'Invalid roster import batch';end if;
 v_published=coalesce((p_data->>'published')::boolean,true);replace_existing=coalesce((p_data->>'replace_existing')::boolean,false);
 if p_action='save' and not coalesce((p_data->>'confirmed')::boolean,false) then raise exception 'Review and confirm roster before saving';end if;
 if p_action='save' then perform pg_advisory_xact_lock(hashtextextended(p_org::text||':roster-import',0));end if;
 for j in select value from jsonb_array_elements(p_data->'rows') loop
  i=i+1;
  begin
   v=inlist_v2_private.prepare_roster_import(p_org,a,o,j);mid=(v->>'member_id')::uuid;d=(v->>'date')::date;key=mid::text||':'||d::text;
   if key=any(seen) then raise exception 'Duplicate employee and duty date in import';end if;seen=array_append(seen,key);
   if p_action='preview' then rows=rows||jsonb_build_array((v-'member_id')||jsonb_build_object('index',i,'ok',true));continue;end if;
   select * into r from public.inlist_v2_rosters where org_id=p_org and member_id=mid and work_date=d for update;
   beforej=case when found then to_jsonb(r) end;
   if beforej is not null then
    if not replace_existing or md5(beforej::text) is distinct from j->>'expected_version' then raise exception 'Existing roster changed or replacement not confirmed: refresh preview';end if;
    update public.inlist_v2_rosters set start_at=(v->>'start_at')::timestamptz,end_at=(v->>'end_at')::timestamptz,shift_name=v->>'shift_name',published=v_published,is_weekly_off=(v->>'is_weekly_off')::boolean,shift_blocks=v->'shift_blocks'
    where id=r.id returning to_jsonb(inlist_v2_rosters) into afterj;
   else
    if nullif(j->>'expected_version','') is not null then raise exception 'Roster changed: refresh preview';end if;
    insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off,shift_blocks)
    values(p_org,mid,d,(v->>'start_at')::timestamptz,(v->>'end_at')::timestamptz,v->>'shift_name',v_published,(v->>'is_weekly_off')::boolean,v->'shift_blocks')
    on conflict(org_id,member_id,work_date) do nothing returning to_jsonb(inlist_v2_rosters) into afterj;
    if not found then raise exception 'Roster changed during import: refresh preview';end if;
   end if;
   insert into inlist_v2_private.roster_import_audit(org_id,member_id,actor,duty_date,before_record,after_record) values(p_org,mid,auth.uid(),d,beforej,afterj);
   n=n+1;if not mid=any(affected) then affected=array_append(affected,mid);end if;
  exception when others then
   if p_action='save' then raise;end if;
   rows=rows||jsonb_build_array(jsonb_build_object('index',i,'ok',false,'error',case when sqlstate='P0001' then sqlerrm else 'Invalid date, shift or employee code' end));
  end;
 end loop;
 if p_action='preview' then return jsonb_build_object('rows',rows);end if;
 if v_published then
  foreach mid in array affected loop perform inlist_v2_private.notify(p_org,mid,'Roster updated','Your published roster was updated by a bulk roster upload. Open Shift Roster for dates and duty places.');end loop;
 end if;
 insert into public.inlist_v2_audit(org_id,actor,action,details) values(p_org,auth.uid(),'roster_import',jsonb_build_object('count',n,'published',v_published,'replace_existing',replace_existing));
 return jsonb_build_object('saved',n,'notified',case when v_published then cardinality(affected) else 0 end);
end $$;
revoke all on function public.inlist_v2_roster_import(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_roster_import(uuid,text,jsonb) to authenticated;

