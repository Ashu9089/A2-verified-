-- Owner's existing handover_required remains the default. Master overrides individual staff.
create table inlist_v2_private.leave_handover_override(
 org_id uuid not null references public.inlist_v2_organizations(id) on delete cascade,
 member_id uuid not null references public.inlist_v2_members(id) on delete cascade,
 required boolean not null,
 primary key(org_id,member_id)
);
alter table inlist_v2_private.leave_handover_override enable row level security;
revoke all on inlist_v2_private.leave_handover_override from public,anon,authenticated;
create function inlist_v2_private.leave_handover_required(a public.inlist_v2_members)
returns boolean language sql stable set search_path='' as $$
 select coalesce((select coalesce(x.required,o.handover_required) from public.inlist_v2_organizations o
 left join inlist_v2_private.leave_handover_override x on x.org_id=o.id and x.member_id=a.id where o.id=a.org_id),false)
$$;
revoke all on function inlist_v2_private.leave_handover_required(public.inlist_v2_members) from public,anon,authenticated;

create function public.inlist_v2_leave_handover_policy(p_org uuid,p_action text,p_data jsonb default '{}')
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.inlist_v2_organizations%rowtype;a public.inlist_v2_members%rowtype;mid uuid;mode text;reason text;q text;after_code text;prior boolean;new_value boolean;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null or not coalesce(inlist_v2_private.is_verified_developer(),false) then raise exception 'Master Developer required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org and archived_at is null;
 if not found then raise exception 'Company unavailable';end if;
 if p_action='status' then return jsonb_build_object('default_required',o.handover_required);end if;
 if p_action='staff' then
  q=lower(left(trim(coalesce(p_data->>'q','')),100));after_code=coalesce(p_data->>'after','');
  return (select jsonb_build_object('rows',coalesce(jsonb_agg(to_jsonb(t) order by t.employee_code),'[]'::jsonb),'next',case when count(*)=50 then max(t.employee_code) end)
   from(select m.id,m.name,m.employee_code,m.role,m.department,m.enabled,x.required as override,inlist_v2_private.leave_handover_required(m) as required
   from public.inlist_v2_members m left join inlist_v2_private.leave_handover_override x on x.org_id=m.org_id and x.member_id=m.id
   where m.org_id=p_org and m.staff_trashed_at is null and m.employee_code>after_code
   and(q='' or strpos(lower(m.employee_code||' '||m.name),q)>0) order by m.employee_code limit 50)t);
 end if;
 if p_action not in ('save_staff','save_default') or p_action is null then raise exception 'Unknown handover policy action';end if;
 reason=trim(coalesce(p_data->>'reason',''));if length(reason) not between 3 and 500 then raise exception 'Audit reason required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org and archived_at is null for update;
 if not found then raise exception 'Company unavailable';end if;
 if p_action='save_default' then
  if jsonb_typeof(p_data->'required') is distinct from 'boolean' then raise exception 'Choose ON or OFF';end if;
  new_value=(p_data->>'required')::boolean;
  update public.inlist_v2_organizations set handover_required=new_value where id=p_org;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'leave_handover_default',p_org,jsonb_build_object('before',o.handover_required,'after',new_value,'reason',reason));
  return jsonb_build_object('ok',true);
 end if;
 mid=(p_data->>'member_id')::uuid;mode=p_data->>'mode';if mode is null or mode not in ('inherit','on','off') then raise exception 'Choose ON, OFF or Inherit';end if;
 select * into a from public.inlist_v2_members where id=mid and org_id=p_org and staff_trashed_at is null for share;
 if not found then raise exception 'Employee unavailable';end if;
 select x.required into prior from inlist_v2_private.leave_handover_override x where x.org_id=p_org and x.member_id=mid;
 new_value=case mode when 'on' then true when 'off' then false else null end;
 if new_value is null then delete from inlist_v2_private.leave_handover_override where org_id=p_org and member_id=mid;
 else insert into inlist_v2_private.leave_handover_override(org_id,member_id,required) values(p_org,mid,new_value)
 on conflict(org_id,member_id) do update set required=excluded.required;end if;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'leave_handover_staff',mid,jsonb_build_object('before',prior,'after',new_value,'mode',mode,'reason',reason));
 return jsonb_build_object('ok',true,'required',inlist_v2_private.leave_handover_required(a));
end $$;
revoke all on function public.inlist_v2_leave_handover_policy(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_leave_handover_policy(uuid,text,jsonb) to authenticated;

do $patch$
declare src text;modified text;
begin
 src=pg_get_functiondef('public.inlist_v2_handover_colleagues(uuid,text)'::regprocedure);
 modified=replace(src,$old$return jsonb_build_object('profile_ready',$old$,$new$if not inlist_v2_private.leave_handover_required(a) then return jsonb_build_object('required',false,'profile_ready',true,'rows','[]'::jsonb);end if;
 return jsonb_build_object('required',true,'profile_ready',$new$);
 if modified=src then raise exception 'Expected handover colleague result not found';end if;execute modified;
 src=pg_get_functiondef('public.inlist_v2_action(text,uuid,jsonb)'::regprocedure);
 modified=replace(src,$old$if o.handover_required and nullif(p_data->>'partner_id','') is null then raise exception 'Choose a handover colleague'; end if;$old$,$new$-- Synchronize with the Owner/default and Master/individual policy writes.
 perform 1 from public.inlist_v2_organizations z where z.id=p_org for share;
 o.handover_required=inlist_v2_private.leave_handover_required(a);
 if not o.handover_required then p_data=p_data-'partner_id'-'handover';end if;
 if o.handover_required and nullif(p_data->>'partner_id','') is null then raise exception 'Choose a handover colleague'; end if;$new$);
 if modified=src then raise exception 'Expected leave submission gate not found';end if;execute modified;
end $patch$;
