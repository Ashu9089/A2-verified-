-- V105: color per individual Owner, without altering existing access flags.
alter table public.inlist_v2_members add column developer_upcoming_staff_color text not null default '#f2f3f5'
 check (developer_upcoming_staff_color ~ '^#[0-9a-f]{6}$');
create or replace function inlist_v2_private.guard_upcoming_staff_permission()
returns trigger language plpgsql set search_path='' as $$
begin
 if (tg_op='INSERT' and (new.developer_upcoming_staff_enabled or new.developer_upcoming_staff_color<>'#f2f3f5'))
    or (tg_op='UPDATE' and (new.developer_upcoming_staff_enabled is distinct from old.developer_upcoming_staff_enabled or new.developer_upcoming_staff_color is distinct from old.developer_upcoming_staff_color)) then
  if not coalesce(inlist_v2_private.is_verified_developer(),false) then raise exception 'Master Developer required for Upcoming Staff permission or card color' using errcode='42501';end if;
 end if;
 return new;
end $$;
revoke all on function inlist_v2_private.guard_upcoming_staff_permission() from public,anon,authenticated;

do $m$
declare src text; anchor text:=$a$inlist_v2_private.upcoming_staff(p_org,now(),null,'','',false))$a$; revised text;
begin
 src=pg_get_functiondef('public.inlist_v2_dashboard(uuid,text,jsonb)'::regprocedure);
 if (length(src)-length(replace(src,anchor,'')))/length(anchor)<>1 then raise exception 'Unexpected Upcoming Staff summary anchor';end if;
 revised=replace(src,anchor,$a$inlist_v2_private.upcoming_staff(p_org,now(),null,'','',false)||jsonb_build_object('color',a.developer_upcoming_staff_color))$a$);
 execute revised;
end $m$;

create or replace function public.inlist_v2_dashboard_upcoming(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype; o public.inlist_v2_organizations%rowtype; e text; why text; mid uuid; slot timestamptz; chosen_color text;
begin
 e=inlist_v2_private.verified_email();
 if auth.uid() is null or e is null then raise exception 'Verified sign in required' using errcode='42501';end if;
 if p_action in ('developer_get','developer_save') then
  if not coalesce(inlist_v2_private.is_verified_developer(),false) then raise exception 'Master Developer required' using errcode='42501';end if;
  select * into o from public.inlist_v2_organizations where id=p_org;
  if not found then raise exception 'Unknown company';end if;
  if p_action='developer_save' then
   mid=nullif(p_data->>'member_id','')::uuid;
   why=trim(coalesce(p_data->>'reason',''));
   if length(why) not between 3 and 1000 or jsonb_typeof(p_data->'enabled') is distinct from 'boolean' or jsonb_typeof(p_data->'expected') is distinct from 'boolean' then raise exception 'Permission and audit reason required';end if;
   select * into a from public.inlist_v2_members where org_id=p_org and id=mid and role='owner' and staff_trashed_at is null for update;
   if not found then raise exception 'Company Owner required';end if;
   if a.developer_upcoming_staff_enabled is distinct from (p_data->>'expected')::boolean then raise exception 'Permission changed; reopen and review';end if;
   chosen_color=a.developer_upcoming_staff_color;
   if p_data?'color' then
    if jsonb_typeof(p_data->'color') is distinct from 'string' or (p_data->>'color') !~ '^#[0-9A-Fa-f]{6}$' or jsonb_typeof(p_data->'expected_color') is distinct from 'string' then raise exception 'Valid six-digit card color and previous color required';end if;
    if lower(p_data->>'expected_color') is distinct from a.developer_upcoming_staff_color then raise exception 'Card color changed; reopen and review';end if;
    chosen_color=lower(p_data->>'color');
   end if;
   update public.inlist_v2_members set developer_upcoming_staff_enabled=(p_data->>'enabled')::boolean,developer_upcoming_staff_color=chosen_color where id=mid and org_id=p_org;
   insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'developer:upcoming_staff_permission',mid,jsonb_build_object('enabled',(p_data->>'enabled')::boolean,'old_color',a.developer_upcoming_staff_color,'color',chosen_color,'reason',why));
  end if;
  return jsonb_build_object('company',o.name,'owners',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'name',m.name,'employee_code',m.employee_code,'enabled',m.developer_upcoming_staff_enabled,'color',m.developer_upcoming_staff_color) order by m.employee_code) from public.inlist_v2_members m where m.org_id=p_org and m.role='owner' and m.staff_trashed_at is null),'[]'::jsonb));
 end if;
 if p_action is distinct from 'list' then raise exception 'Unknown upcoming staff action';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and role='owner' and enabled and not suspended and staff_trashed_at is null;
 if not found then raise exception 'Company Owner required' using errcode='42501';end if;
 select * into o from public.inlist_v2_organizations where id=p_org;
 if not found or not inlist_v2_private.upcoming_staff_allowed(a,o) then raise exception 'Upcoming Staff disabled by Developer' using errcode='42501';end if;
 slot=nullif(p_data->>'slot','')::timestamptz;
 if slot is not null and (slot<=now() or slot>now()+interval '7 days') then raise exception 'Shift time passed or changed. Refresh the dashboard.';end if;
 return inlist_v2_private.upcoming_staff(p_org,now(),slot,left(trim(coalesce(p_data->>'q','')),100),left(coalesce(p_data->>'after',''),60),true);
end $$;
revoke all on function public.inlist_v2_dashboard_upcoming(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_dashboard_upcoming(uuid,text,jsonb) to authenticated;
