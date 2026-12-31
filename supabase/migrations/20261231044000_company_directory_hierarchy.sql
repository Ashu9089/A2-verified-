-- Owner-curated display directory, entirely separate from operational manager/approval routing.
create table inlist_v2_private.directory_nodes (
 org_id uuid not null references public.inlist_v2_organizations(id) on delete cascade,
 member_id uuid not null, parent_id uuid, updated_at timestamptz not null default now(),
 primary key(org_id,member_id),
 foreign key(org_id,member_id) references public.inlist_v2_members(org_id,id) on delete cascade,
 check(parent_id is distinct from member_id)
);
create index directory_nodes_parent_idx on inlist_v2_private.directory_nodes(org_id,parent_id,member_id);
alter table inlist_v2_private.directory_nodes enable row level security;
revoke all on inlist_v2_private.directory_nodes from public,anon,authenticated;

create function inlist_v2_private.directory_visible(p_org uuid)
returns table(member_id uuid,parent_id uuid,depth integer) language sql stable set search_path='' as $$
 with recursive visible(member_id,parent_id,depth) as (
  select n.member_id,n.parent_id,1 from inlist_v2_private.directory_nodes n
  join public.inlist_v2_members m on m.org_id=n.org_id and m.id=n.member_id
  where n.org_id=p_org and n.parent_id is null and m.role<>'owner' and m.enabled and not m.suspended and m.staff_trashed_at is null
  union all
  select n.member_id,n.parent_id,v.depth+1 from visible v join inlist_v2_private.directory_nodes n on n.org_id=p_org and n.parent_id=v.member_id
  join public.inlist_v2_members m on m.org_id=n.org_id and m.id=n.member_id
  where v.depth<8 and m.role<>'owner' and m.enabled and not m.suspended and m.staff_trashed_at is null
 ) select * from visible;
$$;
revoke all on function inlist_v2_private.directory_visible(uuid) from public,anon,authenticated;

create function public.inlist_v2_company_directory(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare owner_view boolean; a public.inlist_v2_members%rowtype; o public.inlist_v2_organizations%rowtype;
 root jsonb; rows jsonb; mid uuid; pid uuid; old inlist_v2_private.directory_nodes%rowtype; was_found boolean;
 q text:=left(trim(coalesce(p_data->>'q','')),100); offst integer:=least(100000,greatest(0,coalesce((p_data->>'offset')::int,0)));
 lim integer; total integer; max_depth integer; sub_depth integer; cycle_found boolean;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified email required'; end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;
 if not found or not coalesce('directory'=any(o.features),false) then raise exception 'Directory unavailable';end if;
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=inlist_v2_private.verified_email() and enabled and not suspended and staff_trashed_at is null;
 if not found or coalesce('directory'=any(a.developer_blocked_features),false) then raise exception 'Directory access denied';end if;
 owner_view=a.role='owner'; mid=nullif(p_data->>'member_id','')::uuid;pid=nullif(p_data->>'parent_id','')::uuid;
 if p_action in ('children','search') then
   select jsonb_build_object('id',m.id,'name',m.name,'employee_code',m.employee_code,'department',m.department,'designation',m.designation,'role',m.role,
     'image',replace(encode(f.image_data,'base64'),chr(10),''))
   into root from public.inlist_v2_members m left join inlist_v2_private.profile_photos f on f.org_id=m.org_id and f.kind='staff' and f.subject_id=m.id
   where m.org_id=p_org and m.role='owner' and m.enabled and not m.suspended and m.staff_trashed_at is null order by m.created_at,m.id limit 1;
   if root is null then raise exception 'Company owner unavailable';end if;
   if pid is not null and not exists(select 1 from inlist_v2_private.directory_visible(p_org) v where v.member_id=pid) then raise exception 'Directory branch unavailable';end if;
   select count(*)+1 into total from inlist_v2_private.directory_visible(p_org);
   with vis as materialized(select * from inlist_v2_private.directory_visible(p_org)), page as (
    select v.member_id,v.parent_id,v.depth,m.name,m.employee_code,m.department,m.designation,m.role,
      (select count(*) from vis c where c.parent_id=v.member_id) children
    from vis v join public.inlist_v2_members m on m.org_id=p_org and m.id=v.member_id
    where (p_action='children' and v.parent_id is not distinct from pid) or
      (p_action='search' and (position(lower(q) in lower(coalesce(m.name,'')))>0 or position(lower(q) in lower(coalesce(m.employee_code,'')))>0 or position(lower(q) in lower(coalesce(m.department,'')))>0))
    order by lower(m.name),m.id offset offst limit 13
   )
   select coalesce(jsonb_agg(to_jsonb(p)||jsonb_build_object('id',p.member_id,'image',replace(encode(f.image_data,'base64'),chr(10),'')) order by lower(p.name),p.member_id),'[]'::jsonb)
    into rows from page p left join inlist_v2_private.profile_photos f on f.org_id=p_org and f.kind='staff' and f.subject_id=p.member_id;
   return jsonb_build_object('root',root,'people',total,'owner',owner_view,'rows',rows,'more',jsonb_array_length(rows)>12);
 end if;
 if not owner_view then raise exception 'Owner permission required';end if;
 if p_action in ('candidates','edit','parents') then
  with page as (
   select m.id,m.name,m.employee_code,m.department,m.designation,n.parent_id,n.updated_at,
    (m.enabled and not m.suspended and m.staff_trashed_at is null) active,
    (select count(*) from inlist_v2_private.directory_nodes c where c.org_id=p_org and c.parent_id=m.id) children
   from public.inlist_v2_members m left join inlist_v2_private.directory_nodes n on n.org_id=m.org_id and n.member_id=m.id
   where m.org_id=p_org and m.role<>'owner'
    and ((p_action='candidates' and n.member_id is null and m.enabled and not m.suspended and m.staff_trashed_at is null)
     or (p_action='edit' and n.member_id is not null)
     or (p_action='parents' and m.id is distinct from mid and exists(select 1 from inlist_v2_private.directory_visible(p_org) v where v.member_id=m.id)))
    and (position(lower(q) in lower(coalesce(m.name,'')))>0 or position(lower(q) in lower(coalesce(m.employee_code,'')))>0 or position(lower(q) in lower(coalesce(m.department,'')))>0)
   order by lower(m.name),m.id offset offst limit 31
  ) select coalesce(jsonb_agg(to_jsonb(p) order by lower(p.name),p.id),'[]'::jsonb) into rows from page p;
  return jsonb_build_object('rows',rows,'more',jsonb_array_length(rows)>30);
 end if;
 if p_action is null or p_action not in ('add','move','remove') then raise exception 'Unknown directory action';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_org::text||':company-directory',0));
 select * into old from inlist_v2_private.directory_nodes n where n.org_id=p_org and n.member_id=mid; was_found=found;
 if p_action='add' then
  if was_found then raise exception 'Already added. Refresh the directory';end if;
 elsif not was_found or old.updated_at is distinct from nullif(p_data->>'expected_updated_at','')::timestamptz then
  raise exception 'Directory changed. Refresh and try again';
 end if;
 if p_action='remove' then
  if exists(select 1 from inlist_v2_private.directory_nodes n where n.org_id=p_org and n.parent_id=mid) then raise exception 'Move or remove direct team members first';end if;
  delete from inlist_v2_private.directory_nodes where org_id=p_org and member_id=mid;
 else
  if not exists(select 1 from public.inlist_v2_members m where m.org_id=p_org and m.id=mid and m.role<>'owner' and m.enabled and not m.suspended and m.staff_trashed_at is null) then raise exception 'Active staff required';end if;
  if pid is null then max_depth=0;else
   select depth into max_depth from inlist_v2_private.directory_visible(p_org) v where v.member_id=pid;
   if not found then raise exception 'Choose a visible parent in this company';end if;
  end if;
  with recursive descendants(id,depth,path) as (
   select mid,1,array[mid] union all
   select n.member_id,d.depth+1,d.path||n.member_id from descendants d join inlist_v2_private.directory_nodes n on n.org_id=p_org and n.parent_id=d.id where not n.member_id=any(d.path) and d.depth<=8
  ) select max(depth),coalesce(bool_or(id=pid),false) into sub_depth,cycle_found from descendants;
  if cycle_found or pid=mid then raise exception 'Directory cycle not allowed';end if;
  if max_depth+sub_depth>8 then raise exception 'Directory limited to eight levels';end if;
  insert into inlist_v2_private.directory_nodes(org_id,member_id,parent_id) values(p_org,mid,pid)
  on conflict(org_id,member_id) do update set parent_id=excluded.parent_id,updated_at=clock_timestamp();
 end if;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'directory_'||p_action,mid,jsonb_build_object('before_parent',old.parent_id,'after_parent',pid,'display_only',true));
 return jsonb_build_object('ok',true);
end $$;
revoke all on function public.inlist_v2_company_directory(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_company_directory(uuid,text,jsonb) to authenticated;

-- Preserve the live backup function and all existing authorization; extend only its manifest.
do $$
declare src text; changed text; anchor text:='''inlist_v2_private.careers_applications'',coalesce((select jsonb_agg(to_jsonb(t)) from inlist_v2_private.careers_applications t where t.org_id=p_org),''[]''::jsonb),';
begin
 src=pg_get_functiondef('public.inlist_v2_company_backup(uuid,text)'::regprocedure);
 if position(anchor in src)=0 or position('''version'',5' in src)=0 then raise exception 'Expected V5 backup manifest not found';end if;
 changed=replace(src,anchor,anchor||chr(10)||'  ''inlist_v2_private.directory_nodes'',coalesce((select jsonb_agg(to_jsonb(t)) from inlist_v2_private.directory_nodes t where t.org_id=p_org),''[]''::jsonb),');
 changed=replace(changed,'''version'',5','''version'',6');
 execute changed;
end $$;
