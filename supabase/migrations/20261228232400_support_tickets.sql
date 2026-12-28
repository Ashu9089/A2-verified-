create table if not exists inlist_v2_private.support_tickets (
 id uuid primary key default gen_random_uuid(),org_id uuid not null references public.inlist_v2_organizations(id) on delete cascade,member_id uuid not null references public.inlist_v2_members(id),requester_name text not null,requester_code text not null,subject text not null check(length(subject) between 3 and 120),category text not null check(category in ('attendance','biometric','roster','leave','payroll','account','permissions','other')),priority text not null check(priority in ('low','normal','high','urgent')),description text not null check(length(description) between 5 and 4000),status text not null default 'pending' check(status in ('pending','in_progress','resolved')),screenshot_b64 text check(screenshot_b64 is null or length(screenshot_b64)<=204800),created_at timestamptz not null default now(),updated_at timestamptz not null default now(),unique(org_id,id));
create table if not exists inlist_v2_private.support_ticket_replies (
 id bigint generated always as identity primary key,org_id uuid not null,ticket_id uuid not null,author_member_id uuid references public.inlist_v2_members(id),author_kind text not null check(author_kind in ('member','developer')),author_name text not null,actor_id uuid not null,message text not null check(length(message) between 1 and 4000),old_status text not null,new_status text not null,created_at timestamptz not null default now(),foreign key(org_id,ticket_id) references inlist_v2_private.support_tickets(org_id,id) on delete cascade);
alter table inlist_v2_private.support_tickets enable row level security;
alter table inlist_v2_private.support_ticket_replies enable row level security;
revoke all on inlist_v2_private.support_tickets,inlist_v2_private.support_ticket_replies from public,anon,authenticated;
create index if not exists inlist_support_tickets_list_idx on inlist_v2_private.support_tickets(org_id,updated_at desc,id desc);
create index if not exists inlist_support_tickets_member_idx on inlist_v2_private.support_tickets(org_id,member_id,updated_at desc,id desc);
create index if not exists inlist_support_ticket_replies_ticket_idx on inlist_v2_private.support_ticket_replies(org_id,ticket_id,id);
create or replace function public.inlist_v2_support_tickets(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;t inlist_v2_private.support_tickets%rowtype;dev boolean:=false;wide boolean:=false;tid uuid;sb text;cat text;pri text;body text;image text;raw bytea;stat text;next_stat text;before_time timestamptz;before_id uuid;result jsonb;counts jsonb;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified sign in required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org;if not found then raise exception 'Company unavailable';end if;
 dev=coalesce(inlist_v2_private.is_verified_developer(),false);
 if not dev then
  select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=inlist_v2_private.verified_email() and enabled and not suspended and staff_trashed_at is null;
  if not found or not o.active or o.archived_at is not null or o.suspended_at is not null then raise exception 'Company access denied';end if;
 end if;
 wide=dev or coalesce(a.role='owner',false);
 if p_action='list' then
  stat=coalesce(p_data->>'status','all');if stat not in ('all','pending','in_progress','resolved') then raise exception 'Invalid status filter';end if;
  before_time=nullif(p_data->>'before_time','')::timestamptz;before_id=nullif(p_data->>'before_id','')::uuid;
  if (before_time is null)<>(before_id is null) then raise exception 'Invalid ticket cursor';end if;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.updated_at desc,x.id desc),'[]') into result from (select id,subject,category,priority,status,requester_name,requester_code,created_at,updated_at,screenshot_b64 is not null has_screenshot from inlist_v2_private.support_tickets where org_id=p_org and (wide or member_id=a.id) and (stat='all' or status=stat) and (before_time is null or (updated_at,id)<(before_time,before_id)) order by updated_at desc,id desc limit 50)x;
  select jsonb_build_object('pending',count(*) filter(where status='pending'),'in_progress',count(*) filter(where status='in_progress'),'resolved',count(*) filter(where status='resolved')) into counts from inlist_v2_private.support_tickets where org_id=p_org and (wide or member_id=a.id);
  return jsonb_build_object('rows',result,'counts',counts,'developer',dev,'owner',coalesce(a.role='owner',false),'company',o.name);
 end if;
 if p_action='create' then
  if dev then raise exception 'Open company member view to create a ticket';end if;
  sb=trim(coalesce(p_data->>'subject',''));cat=coalesce(p_data->>'category','');pri=coalesce(p_data->>'priority','normal');body=trim(coalesce(p_data->>'description',''));image=nullif(p_data->>'screenshot_b64','');
  if length(sb) not between 3 and 120 or length(body) not between 5 and 4000 or cat not in ('attendance','biometric','roster','leave','payroll','account','permissions','other') or pri not in ('low','normal','high','urgent') then raise exception 'Enter valid subject, category, priority and description';end if;
  if image is not null then
   if length(image)>204800 or image !~ '^[A-Za-z0-9+/]+={0,2}$' or length(image)%4<>0 then raise exception 'Compressed JPEG screenshot required (max 150 KB)';end if;
   raw=decode(image,'base64');if octet_length(raw) not between 4 and 153600 or substring(raw from 1 for 3)<>decode('ffd8ff','hex') or substring(raw from octet_length(raw)-1 for 2)<>decode('ffd9','hex') then raise exception 'Invalid JPEG screenshot';end if;
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_org::text||':'||a.id::text||':support',0));
  if (select count(*) from inlist_v2_private.support_tickets where org_id=p_org and member_id=a.id and created_at>=now()-interval '24 hours')>=10 then raise exception 'You have reached 10 new tickets in 24 hours; reply to an existing ticket instead';end if;
  insert into inlist_v2_private.support_tickets(org_id,member_id,requester_name,requester_code,subject,category,priority,description,screenshot_b64) values(p_org,a.id,a.name,a.employee_code,sb,cat,pri,body,image) returning id into tid;
  return jsonb_build_object('ok',true,'id',tid);
 end if;
 if p_action not in ('get','reply') or p_action is null then raise exception 'Unknown ticket action';end if;
 tid=nullif(p_data->>'id','')::uuid;
 if p_action='get' then
  select * into t from inlist_v2_private.support_tickets where org_id=p_org and id=tid and (wide or member_id=a.id);
  if not found then raise exception 'Ticket unavailable';end if;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.id),'[]') into result from (select id,author_kind,author_name,message,old_status,new_status,created_at from inlist_v2_private.support_ticket_replies where org_id=p_org and ticket_id=tid order by id limit 200)x;
  return jsonb_build_object('ticket',to_jsonb(t)-'member_id','replies',result,'developer',dev);
 end if;
 select * into t from inlist_v2_private.support_tickets where org_id=p_org and id=tid and (wide or member_id=a.id) for update;
 if not found then raise exception 'Ticket unavailable';end if;
 body=trim(coalesce(p_data->>'message',''));if length(body) not between 1 and 4000 then raise exception 'Reply required (maximum 4000 characters)';end if;
 if (select count(*) from inlist_v2_private.support_ticket_replies where org_id=p_org and ticket_id=tid)>=200 then raise exception 'Conversation limit reached. Create a new ticket referencing this ticket number';end if;
 if dev then next_stat=coalesce(p_data->>'status',t.status);if next_stat not in ('pending','in_progress','resolved') then raise exception 'Invalid ticket status';end if;
 else
  if p_data?'status' then raise exception 'Only developer can set ticket status';end if;
  next_stat=case when t.status='resolved' then 'pending' else t.status end;
 end if;
 insert into inlist_v2_private.support_ticket_replies(org_id,ticket_id,author_member_id,author_kind,author_name,actor_id,message,old_status,new_status) values(p_org,tid,case when dev then null else a.id end,case when dev then 'developer' else 'member' end,case when dev then 'IN-LIST Developer' else a.name end,auth.uid(),body,t.status,next_stat);
 update inlist_v2_private.support_tickets set status=next_stat,updated_at=now() where org_id=p_org and id=tid;
 return jsonb_build_object('ok',true,'status',next_stat);
end $$;
revoke all on function public.inlist_v2_support_tickets(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_support_tickets(uuid,text,jsonb) to authenticated;
