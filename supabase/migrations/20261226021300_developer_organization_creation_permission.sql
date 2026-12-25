-- IN-LIST V2: verified-email organization registration permission gate.
create table if not exists inlist_v2_private.organization_creation_grants (
 email text primary key check(email=lower(trim(email)) and length(email)<=254),
 enabled boolean not null default true,
 remaining integer not null check(remaining between 0 and 100),
 expires_on date,
 granted_by uuid not null,
 updated_at timestamptz not null default now(),
 reason text not null
);
alter table inlist_v2_private.organization_creation_grants enable row level security;
revoke all on inlist_v2_private.organization_creation_grants from public,anon,authenticated;

create table if not exists inlist_v2_private.organization_creation_audit (
 id bigint generated always as identity primary key,
 email text not null,
 actor uuid not null,
 action text not null check(action in ('grant','revoke','consume')),
 remaining integer,
 expires_on date,
 org_id uuid,
 reason text not null,
 created_at timestamptz not null default now()
);
alter table inlist_v2_private.organization_creation_audit enable row level security;
revoke all on inlist_v2_private.organization_creation_audit from public,anon,authenticated;

create or replace function inlist_v2_private.can_register_organization()
returns boolean language sql stable security definer set search_path='' as $$
 select inlist_v2_private.is_verified_developer() or exists(
   select 1 from inlist_v2_private.organization_creation_grants g
   where g.email=inlist_v2_private.verified_email() and g.enabled and g.remaining>0
   and (g.expires_on is null or g.expires_on>=(now() at time zone 'Asia/Kolkata')::date))
$$;
revoke all on function inlist_v2_private.can_register_organization() from public,anon,authenticated;

create or replace function inlist_v2_private.enforce_organization_registration()
returns trigger language plpgsql security definer set search_path='' as $$
declare em text; left_count integer; valid_until date;
begin
 em=inlist_v2_private.verified_email();
 if em is null then raise exception 'Verified email required to create a company'; end if;
 if inlist_v2_private.is_verified_developer() then return new;end if;
 -- Atomic consume prevents concurrent requests from using the same permission twice.
 update inlist_v2_private.organization_creation_grants g
 set remaining=g.remaining-1,enabled=g.remaining>1,updated_at=now()
 where g.email=em and g.enabled and g.remaining>0 and (g.expires_on is null or g.expires_on>=(now() at time zone 'Asia/Kolkata')::date)
 returning g.remaining,g.expires_on into left_count,valid_until;
 if not found then raise exception 'Organization creation is locked. Ask the developer for permission.';end if;
 insert into inlist_v2_private.organization_creation_audit(email,actor,action,remaining,expires_on,org_id,reason)
 values(em,auth.uid(),'consume',left_count,valid_until,new.id,'Organization registration permission used');
 return new;
end $$;
revoke all on function inlist_v2_private.enforce_organization_registration() from public,anon,authenticated;
create trigger inlist_v2_organization_creation_gate before insert on public.inlist_v2_organizations for each row execute function inlist_v2_private.enforce_organization_registration();

create or replace function public.inlist_v2_registration_permissions(p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare em text;why text;quota integer;until_date date;q text;after_email text;
begin
 if not inlist_v2_private.is_verified_developer() then raise exception 'Verified developer required';end if;
 if p_action='list' then
  q=left(lower(trim(coalesce(p_data->>'q',''))),254);after_email=coalesce(p_data->>'after','');
  return jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(x) order by x.email) from (
   select g.email,g.enabled,g.remaining,g.expires_on,g.updated_at,
          case when g.enabled and g.remaining>0 and (g.expires_on is null or g.expires_on>=(now() at time zone 'Asia/Kolkata')::date) then 'allowed'
               when g.remaining=0 then 'used or revoked' when g.expires_on<(now() at time zone 'Asia/Kolkata')::date then 'expired' else 'revoked' end status,
          (select count(*) from inlist_v2_private.organization_creation_audit a where a.email=g.email and a.action='consume') as used_count
   from inlist_v2_private.organization_creation_grants g where (q='' or g.email ilike '%'||q||'%') and g.email>after_email order by g.email limit 50)x),'[]'::jsonb));
 elsif p_action='audit' then
  em=lower(trim(coalesce(p_data->>'email','')));
  if length(em) not between 3 and 254 then raise exception 'Email required';end if;
  return jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at desc,x.id desc) from (
   select a.id,a.action,a.remaining,a.expires_on,a.org_id,a.reason,a.created_at from inlist_v2_private.organization_creation_audit a where a.email=em order by a.created_at desc,a.id desc limit 100)x),'[]'::jsonb));
 end if;
 em=lower(trim(coalesce(p_data->>'email','')));why=trim(coalesce(p_data->>'reason',''));
 if length(em)>254 or em !~ '^[^@ ]+@[^@ ]+\.[^@ ]+$' then raise exception 'Enter valid registration email';end if;
 if length(why) not between 3 and 1000 then raise exception 'Audit reason required';end if;
 if p_action='grant' then
  quota=(p_data->>'quota')::integer;until_date=nullif(p_data->>'expires_on','')::date;
  if quota is null or quota not between 1 and 100 then raise exception 'Permission allows 1 to 100 new companies';end if;
  if until_date is not null and until_date<(now() at time zone 'Asia/Kolkata')::date then raise exception 'Expiry date cannot be in the past';end if;
  insert into inlist_v2_private.organization_creation_grants(email,enabled,remaining,expires_on,granted_by,reason)
  values(em,true,quota,until_date,auth.uid(),why)
  on conflict(email) do update set enabled=true,remaining=excluded.remaining,expires_on=excluded.expires_on,granted_by=excluded.granted_by,reason=excluded.reason,updated_at=now();
  insert into inlist_v2_private.organization_creation_audit(email,actor,action,remaining,expires_on,reason) values(em,auth.uid(),'grant',quota,until_date,why);
 elsif p_action='revoke' then
  update inlist_v2_private.organization_creation_grants set enabled=false,remaining=0,updated_at=now(),reason=why where email=em returning expires_on into until_date;
  if not found then raise exception 'No creation permission exists for this email';end if;
  insert into inlist_v2_private.organization_creation_audit(email,actor,action,remaining,expires_on,reason) values(em,auth.uid(),'revoke',0,until_date,why);
 else raise exception 'Unknown registration permission operation';end if;
 return '{"ok":true}';
end $$;
revoke all on function public.inlist_v2_registration_permissions(text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_registration_permissions(text,jsonb) to authenticated;

create or replace function public.inlist_v2_context()
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare e text;result jsonb;
begin
 e=inlist_v2_private.verified_email();if e is null then raise exception 'Verify your email first';end if;
 select jsonb_build_object('email',e,'developer',inlist_v2_private.is_verified_developer(),'can_create_org',inlist_v2_private.can_register_organization(),
 'memberships',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'org_id',m.org_id,'name',m.name,'role',m.role,'code',o.code,'organization',o.name) order by o.name,o.code) from public.inlist_v2_members m join public.inlist_v2_organizations o on o.id=m.org_id where m.auth_id=auth.uid() and m.email=e and m.enabled and not m.suspended and o.active and o.archived_at is null and o.suspended_at is null),'[]'::jsonb),
 'invitations',coalesce((select jsonb_agg(jsonb_build_object('org_id',m.org_id,'organization',o.name,'code',o.code,'role',m.role) order by o.name,o.code) from public.inlist_v2_members m join public.inlist_v2_organizations o on o.id=m.org_id where m.auth_id is null and m.email=e and m.enabled and not m.suspended and o.active and o.archived_at is null and o.suspended_at is null),'[]'::jsonb)) into result;
 return result;
end $$;

