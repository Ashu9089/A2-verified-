-- Developer removal is reversible. Preserve the issued version and accepted receipt.
alter table inlist_v2_private.appointment_letters add column if not exists deleted_at timestamptz;
alter table inlist_v2_private.appointment_letters add column if not exists deleted_by uuid;
alter table inlist_v2_private.appointment_letters add column if not exists delete_reason text;
create index if not exists appointment_letter_trash_idx on inlist_v2_private.appointment_letters(org_id,deleted_at,id);

create or replace function inlist_v2_private.regional_permissions()
returns text[] language sql immutable set search_path='' as $$
 select array['company_profile','company_status','branches','staff','staff_access','recovery','attendance','roster','approvals','reports','documents','chat','company_settings','support','audit','biometric_monitor','backups','payroll','appointment']
$$;
revoke all on function inlist_v2_private.regional_permissions() from public,anon,authenticated;

-- Trashed records cannot be viewed, edited, issued, signed, or downloaded in the normal Center.
do $m$
declare d text;n text;
begin
 d=pg_get_functiondef('public.inlist_v2_appointment_center(uuid,text,jsonb)'::regprocedure);
 n=replace(d,$old$where org_id=p_org and member_id=target and state in ('issued','accepted')$old$,$new$where org_id=p_org and member_id=target and deleted_at is null and state in ('issued','accepted')$new$);
 if n=d then raise exception 'Cannot install appointment notification trash filter';end if;d=n;
 n=replace(d,$old$where org_id=p_org and id=(p_data->>'id')::uuid and member_id=m.id for update$old$,$new$where org_id=p_org and id=(p_data->>'id')::uuid and member_id=m.id and deleted_at is null for update$new$);
 if n=d then raise exception 'Cannot install draft trash filter';end if;d=n;
 n=replace(d,$old$where ll.org_id=p_org and (own or ll.member_id=a.id and ll.state in ('issued','accepted'))$old$,$new$where ll.org_id=p_org and ll.deleted_at is null and (own or ll.member_id=a.id and ll.state in ('issued','accepted'))$new$);
 if n=d then raise exception 'Cannot install owner/staff list trash filter';end if;d=n;
 n=replace(d,$old$where org_id=p_org and id=(p_data->>'id')::uuid and (own or member_id=a.id and state in ('issued','accepted')) for update$old$,$new$where org_id=p_org and id=(p_data->>'id')::uuid and deleted_at is null and (own or member_id=a.id and state in ('issued','accepted')) for update$new$);
 if n=d then raise exception 'Cannot install appointment access trash filter';end if;execute n;
end $m$;

create or replace function public.inlist_v2_developer_appointment(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare l inlist_v2_private.appointment_letters%rowtype;why text;q text;category text;mid uuid;after_at timestamptz;after_id uuid;
begin
 perform inlist_v2_private.assert_workspace_available(p_org);
 if not inlist_v2_private.regional_can(p_org,'appointment') then raise exception 'Developer appointment permission required';end if;
 if not exists(select from public.inlist_v2_organizations where id=p_org) then raise exception 'Company not found';end if;
 if p_action='list' then
  q=left(trim(coalesce(p_data->>'q','')),100);category=coalesce(p_data->>'category','active');mid=nullif(p_data->>'member_id','')::uuid;after_at=nullif(p_data->>'after_at','')::timestamptz;after_id=nullif(p_data->>'after_id','')::uuid;
  if category not in ('active','trash','all') or (after_at is null)!=(after_id is null) then raise exception 'Invalid appointment list filter';end if;
  return (select jsonb_build_object('rows',coalesce(jsonb_agg(x order by x.created_at desc,x.id desc),'[]'::jsonb),'next',case when count(*)=50 then (jsonb_agg(jsonb_build_object('at',x.created_at,'id',x.id) order by x.created_at desc,x.id desc))->-1 end)
   from (select ll.id,ll.member_id,ll.reference,ll.state,ll.version,ll.created_at,ll.issued_at,ll.accepted_at,ll.deleted_at,ll.delete_reason,ll.payload->>'employee_name' name,ll.payload->>'employee_code' employee_code,ll.payload->>'position' position,ll.payload->>'effective_date' effective_date,
   md5(to_jsonb(ll)::text) row_version
    from inlist_v2_private.appointment_letters ll where ll.org_id=p_org
    and (mid is null or ll.member_id=mid) and (category='all' or category='trash' and ll.deleted_at is not null or category='active' and ll.deleted_at is null)
    and (q='' or ll.reference ilike '%'||q||'%' or ll.payload->>'employee_name' ilike '%'||q||'%' or ll.payload->>'employee_code' ilike q||'%')
    and (after_at is null or (ll.created_at,ll.id)<(after_at,after_id)) order by ll.created_at desc,ll.id desc limit 50)x);
 end if;
 if p_action is null or p_action not in ('trash','restore') then raise exception 'Unknown appointment control';end if;
 why=trim(coalesce(p_data->>'reason',''));
 if length(why) not between 3 and 500 or not coalesce((p_data->>'confirmed')::boolean,false) then raise exception 'Audit reason and confirmation required';end if;
 select * into l from inlist_v2_private.appointment_letters where org_id=p_org and id=(p_data->>'id')::uuid for update;
 if not found then raise exception 'Letter not found in this company';end if;
 if md5(to_jsonb(l)::text) is distinct from p_data->>'row_version' then raise exception 'Letter changed; refresh list first';end if;
 if p_action='trash' then
  if l.deleted_at is not null then raise exception 'Letter already in Trash';end if;
  update inlist_v2_private.appointment_letters set deleted_at=now(),deleted_by=auth.uid(),delete_reason=why,updated_at=now() where id=l.id;
 else
  if l.deleted_at is null then raise exception 'Letter is not in Trash';end if;
  update inlist_v2_private.appointment_letters set deleted_at=null,deleted_by=null,delete_reason=null,updated_at=now() where id=l.id;
 end if;
 insert into inlist_v2_private.appointment_audit(org_id,member_id,letter_id,actor,action,letter_hash,details)
 values(p_org,l.member_id,l.id,auth.uid(),'developer_'||p_action,l.letter_hash,jsonb_build_object('reason',why,'state',l.state,'receipt_hash',l.receipt_hash));
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'developer:appointment_'||p_action,l.id,jsonb_build_object('reason',why,'member_id',l.member_id));
 return jsonb_build_object('ok',true,'state',l.state,'trashed',p_action='trash');
end $$;
revoke all on function public.inlist_v2_developer_appointment(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_developer_appointment(uuid,text,jsonb) to authenticated;

