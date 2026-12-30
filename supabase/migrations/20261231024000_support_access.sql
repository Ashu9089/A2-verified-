-- Independent Support Ticket and WhatsApp access. Preserve existing visibility until the master changes it.
alter table public.inlist_v2_organizations add column developer_ticket_enabled boolean not null default true;
create table inlist_v2_private.support_access_override(
 org_id uuid not null references public.inlist_v2_organizations(id) on delete cascade,
 member_id uuid not null references public.inlist_v2_members(id) on delete cascade,
 ticket_enabled boolean, whatsapp_enabled boolean,
 primary key(org_id,member_id)
);
alter table inlist_v2_private.support_access_override enable row level security;
revoke all on inlist_v2_private.support_access_override from public,anon,authenticated;

create function inlist_v2_private.support_access_allowed(a public.inlist_v2_members, method text)
returns boolean language sql stable set search_path='' as $$
 select coalesce((select o.active and o.archived_at is null and o.suspended_at is null
 and a.enabled and not a.suspended and a.staff_trashed_at is null
 and case method when 'ticket' then coalesce(x.ticket_enabled,o.developer_ticket_enabled)
 when 'whatsapp' then coalesce(x.whatsapp_enabled,o.support_enabled and not a.support_hidden) else false end
 from public.inlist_v2_organizations o left join inlist_v2_private.support_access_override x on x.org_id=o.id and x.member_id=a.id where o.id=a.org_id),false)
$$;
revoke all on function inlist_v2_private.support_access_allowed(public.inlist_v2_members,text) from public,anon,authenticated;

create function inlist_v2_private.current_support_access(p_org uuid)
returns jsonb language sql stable set search_path='' as $$
 select coalesce((select jsonb_build_object('ticket',inlist_v2_private.support_access_allowed(a,'ticket'),'whatsapp',inlist_v2_private.support_access_allowed(a,'whatsapp'))
 from public.inlist_v2_members a where a.org_id=p_org and a.auth_id=auth.uid() and a.email=inlist_v2_private.verified_email()
 and a.enabled and not a.suspended and a.staff_trashed_at is null limit 1),jsonb_build_object('ticket',false,'whatsapp',false))
$$;
revoke all on function inlist_v2_private.current_support_access(uuid) from public,anon,authenticated;

create function public.inlist_v2_support_access(p_org uuid,p_action text,p_data jsonb default '{}')
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.inlist_v2_organizations%rowtype;a public.inlist_v2_members%rowtype;method text;mode text;reason text;mid uuid;enabled boolean;old_value boolean;new_value boolean;q text;after_code text;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null or not coalesce(inlist_v2_private.is_verified_developer(),false) then raise exception 'Master Developer required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org and archived_at is null;
 if not found then raise exception 'Company unavailable';end if;
 if p_action='status' then return jsonb_build_object('ticket_all',o.developer_ticket_enabled,'whatsapp_all',o.support_enabled);end if;
 if p_action='staff' then
  q=lower(left(trim(coalesce(p_data->>'q','')),100));after_code=coalesce(p_data->>'after','');
  return (select jsonb_build_object('rows',coalesce(jsonb_agg(to_jsonb(t) order by t.employee_code),'[]'::jsonb),'next',case when count(*)=50 then max(t.employee_code) end)
   from (select m.id,m.name,m.employee_code,m.role,m.department,m.enabled,
    x.ticket_enabled ticket_override,coalesce(x.whatsapp_enabled,case when m.support_hidden then false end) whatsapp_override,
    inlist_v2_private.support_access_allowed(m,'ticket') ticket,inlist_v2_private.support_access_allowed(m,'whatsapp') whatsapp
    from public.inlist_v2_members m left join inlist_v2_private.support_access_override x on x.org_id=m.org_id and x.member_id=m.id
    where m.org_id=p_org and m.staff_trashed_at is null and m.employee_code>after_code and(q='' or strpos(lower(m.employee_code||' '||m.name),q)>0)
    order by m.employee_code limit 50)t);
 end if;
 if p_action not in ('save_all','save_staff') or p_action is null then raise exception 'Unknown support permission action';end if;
 method=p_data->>'method';if method is null or method not in ('ticket','whatsapp') then raise exception 'Choose support type';end if;
 reason=trim(coalesce(p_data->>'reason',''));if length(reason) not between 3 and 500 then raise exception 'Audit reason required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org and archived_at is null for update;
 if not found then raise exception 'Company unavailable';end if;
 if p_action='save_all' then
  if jsonb_typeof(p_data->'enabled') is distinct from 'boolean' or p_data->'confirmed' is distinct from 'true'::jsonb then raise exception 'Confirm all staff permission';end if;
  enabled=(p_data->>'enabled')::boolean;
  if method='ticket' then
   old_value=o.developer_ticket_enabled;
   update public.inlist_v2_organizations set developer_ticket_enabled=enabled where id=p_org;
   update inlist_v2_private.support_access_override set ticket_enabled=null where org_id=p_org and ticket_enabled is not null;
  else
   old_value=o.support_enabled;
   update public.inlist_v2_organizations set support_enabled=enabled where id=p_org;
   update public.inlist_v2_members set support_hidden=false where org_id=p_org and support_hidden;
   update inlist_v2_private.support_access_override set whatsapp_enabled=null where org_id=p_org and whatsapp_enabled is not null;
  end if;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'support_permission_all',p_org,jsonb_build_object('method',method,'before',old_value,'after',enabled,'overrides_reset',true,'reason',reason));
 else
  mid=(p_data->>'member_id')::uuid;mode=p_data->>'mode';
  if mode is null or mode not in ('allow','deny','inherit') then raise exception 'Choose Allow, Deny or Inherit';end if;
  select * into a from public.inlist_v2_members where id=mid and org_id=p_org and staff_trashed_at is null for update;
  if not found then raise exception 'Staff member unavailable';end if;
  old_value=inlist_v2_private.support_access_allowed(a,method);
  new_value=case mode when 'allow' then true when 'deny' then false else null end;
  if method='whatsapp' then update public.inlist_v2_members set support_hidden=false where org_id=p_org and id=mid;end if;
  insert into inlist_v2_private.support_access_override(org_id,member_id,ticket_enabled,whatsapp_enabled)
  values(p_org,mid,case when method='ticket' then new_value end,case when method='whatsapp' then new_value end)
  on conflict(org_id,member_id) do update set ticket_enabled=case when method='ticket' then excluded.ticket_enabled else support_access_override.ticket_enabled end,
  whatsapp_enabled=case when method='whatsapp' then excluded.whatsapp_enabled else support_access_override.whatsapp_enabled end;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'support_permission_staff',mid,jsonb_build_object('method',method,'before_effective',old_value,'override',new_value,'mode',mode,'reason',reason));
 end if;
 delete from inlist_v2_private.support_access_override where org_id=p_org and ticket_enabled is null and whatsapp_enabled is null;
 return jsonb_build_object('ok',true);
end $$;
revoke all on function public.inlist_v2_support_access(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_support_access(uuid,text,jsonb) to authenticated;

do $patch$
declare src text;modified text;
begin
 src=pg_get_functiondef('public.inlist_v2_support_tickets(uuid,text,jsonb)'::regprocedure);
 modified=replace(src,$old$wide=dev or coalesce(a.role='owner',false);$old$,$new$if not dev then
  perform 1 from public.inlist_v2_organizations where id=p_org for share;
  select * into a from public.inlist_v2_members where id=a.id and org_id=p_org and auth_id=auth.uid() for share;
  if not found or not inlist_v2_private.support_access_allowed(a,'ticket') then raise exception 'Support Tickets disabled by Developer';end if;
 end if;
 wide=dev or coalesce(a.role='owner',false);$new$);
 if modified=src then raise exception 'Expected Support Ticket authorization guard not found';end if;execute modified;
 src=pg_get_functiondef('public.inlist_v2_snapshot(uuid)'::regprocedure);
 modified=replace(src,$old$'face_pilot',inlist_v2_private.face_pilot_status(a),$old$,$new$'face_pilot',inlist_v2_private.face_pilot_status(a),'support_permissions',inlist_v2_private.current_support_access(p_org),$new$);
 if modified=src then raise exception 'Expected snapshot face pilot result not found';end if;execute modified;
 src=pg_get_functiondef('public.inlist_v2_service_status(uuid)'::regprocedure);
 modified=replace(src,$old$'punch_permissions',inlist_v2_private.current_punch_permissions(p_org)$old$,$new$'punch_permissions',inlist_v2_private.current_punch_permissions(p_org),'support_permissions',inlist_v2_private.current_support_access(p_org)$new$);
 if modified=src then raise exception 'Expected service status result not found';end if;execute modified;
end $patch$;
