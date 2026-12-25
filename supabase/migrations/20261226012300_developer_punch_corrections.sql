-- Developer-only punch correction with immutable audit snapshot.
create table if not exists inlist_v2_private.developer_punch_corrections (
 id uuid primary key default gen_random_uuid(),
 org_id uuid not null,
 member_id uuid not null,
 punch_id uuid not null,
 actor uuid not null,
 before_record jsonb not null,
 after_record jsonb not null,
 reason text not null,
 created_at timestamptz not null default now()
);
alter table inlist_v2_private.developer_punch_corrections enable row level security;
revoke all on inlist_v2_private.developer_punch_corrections from public,anon,authenticated;

create or replace function public.inlist_v2_developer_attendance(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare m public.inlist_v2_members%rowtype; p public.inlist_v2_punches%rowtype; d date; d2 date; ts timestamptz; te timestamptz; why text; dr text; beforej jsonb; afterj jsonb; corr uuid; target uuid;
begin
 if not inlist_v2_private.is_verified_developer() then raise exception 'Verified developer required'; end if;
 select * into m from public.inlist_v2_members where org_id=p_org and id=(p_data->>'member_id')::uuid;
 if not found then raise exception 'Employee not found in this company'; end if;
 if p_action='list' then
  d=(p_data->>'from')::date; d2=(p_data->>'to')::date;
  if d is null or d2 is null or d2<d or d2-d>30 then raise exception 'Enter a range of up to 31 days';end if;
  ts=d::timestamp at time zone 'Asia/Kolkata';te=(d2+1)::timestamp at time zone 'Asia/Kolkata';
  return jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(x)||jsonb_build_object('version',md5(to_jsonb(x)::text)) order by x.punch_at desc,x.id) from (select * from public.inlist_v2_punches where org_id=p_org and member_id=m.id and punch_at>=ts and punch_at<te order by punch_at desc,id limit 1000)x),'[]'),
   'roster',coalesce((select jsonb_agg(to_jsonb(x) order by x.work_date) from public.inlist_v2_rosters x where x.org_id=p_org and x.member_id=m.id and x.work_date between d and d2),'[]'));
 elsif p_action='edit' then
  why=trim(coalesce(p_data->>'reason',''));if length(why) not between 3 and 1000 then raise exception 'Audit reason required';end if;
  select * into p from public.inlist_v2_punches where org_id=p_org and member_id=m.id and id=(p_data->>'punch_id')::uuid for update;
  if not found then raise exception 'Punch not found';end if; beforej=to_jsonb(p);
  if md5(beforej::text) is distinct from p_data->>'version' then raise exception 'Punch changed; load list again';end if;
  ts=(p_data->>'punch_at')::timestamptz;dr=p_data->>'direction';
  if ts is null or ts>now() or ts<timestamp '2000-01-01' at time zone 'Asia/Kolkata' or dr is null or dr not in ('in','out') then raise exception 'Invalid punch time or direction';end if;
  if exists(select from public.inlist_v2_punches x where x.org_id=p_org and x.member_id=m.id and x.id<>p.id and x.punch_at=ts and x.direction=dr) then raise exception 'Duplicate punch';end if;
  update public.inlist_v2_punches x set punch_at=ts,direction=dr where id=p.id and org_id=p_org and member_id=m.id returning to_jsonb(x) into afterj;
  insert into inlist_v2_private.developer_punch_corrections(org_id,member_id,punch_id,actor,before_record,after_record,reason) values(p_org,m.id,p.id,auth.uid(),beforej,afterj,why) returning id into corr;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'developer:punch_edit',m.id,jsonb_build_object('reason',why,'correction_id',corr,'punch_id',p.id));
  return jsonb_build_object('ok',true);
 else raise exception 'Unknown attendance action';end if;
end $$;
revoke all on function public.inlist_v2_developer_attendance(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_developer_attendance(uuid,text,jsonb) to authenticated;

