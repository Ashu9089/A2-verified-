-- Existing chat history stays intact. Soft deletion is explicit; restoration is audited.
alter table public.inlist_v2_organizations add column chat_policy jsonb not null default '{}'::jsonb;
alter table public.inlist_v2_members add column chat_overrides jsonb not null default '{}'::jsonb;
alter table public.inlist_v2_messages add column hidden_by uuid[] not null default '{}';
alter table public.inlist_v2_threads add column sender_typing_until timestamptz, add column recipient_typing_until timestamptz;
create index inlist_v2_messages_chat_cursor on public.inlist_v2_messages(thread_id,created_at desc,id desc);
create index inlist_v2_threads_chat_sender on public.inlist_v2_threads(org_id,sender_id,updated_at desc);
create index inlist_v2_threads_chat_recipient on public.inlist_v2_threads(org_id,recipient_id,updated_at desc);

create function inlist_v2_private.chat_allowed(a public.inlist_v2_members,o public.inlist_v2_organizations,k text)
returns boolean language sql stable set search_path='' as $$
 select coalesce(a.org_id=o.id and a.enabled and not a.suspended and a.staff_trashed_at is null and o.active and o.archived_at is null and o.suspended_at is null
 and 'chat'=any(o.features) and not ('chat'=any(a.developer_blocked_features))
 and coalesce((a.chat_overrides->>'chat')::boolean,(o.chat_policy->>'chat')::boolean,true)
 and (k='chat' or coalesce((a.chat_overrides->>k)::boolean,(o.chat_policy->>k)::boolean,true)),false)
$$;
revoke all on function inlist_v2_private.chat_allowed(public.inlist_v2_members,public.inlist_v2_organizations,text) from public,anon,authenticated;

create function inlist_v2_private.chat_flags(a public.inlist_v2_members,o public.inlist_v2_organizations)
returns jsonb language sql stable set search_path='' as $$
 select jsonb_object_agg(k,inlist_v2_private.chat_allowed(a,o,k)) from unnest(array['chat','upload','delete','block','request','send']) k
$$;
revoke all on function inlist_v2_private.chat_flags(public.inlist_v2_members,public.inlist_v2_organizations) from public,anon,authenticated;

create function inlist_v2_private.chat_act(p_org uuid,p_action text,p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;b public.inlist_v2_members%rowtype;t public.inlist_v2_threads%rowtype;
 mid uuid;tid uuid;msg uuid;st text;mode text;q text;after_code text;ts timestamptz;image text;body text;flags jsonb;rows jsonb;tag text;peer_ok boolean;limit_rows int:=40;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified login required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into o from public.inlist_v2_organizations where id=p_org for share;
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=inlist_v2_private.verified_email() and enabled and not suspended and staff_trashed_at is null for share;
 if not found or not inlist_v2_private.chat_allowed(a,o,'chat') then raise exception 'Chat disabled by Developer';end if;
 flags=inlist_v2_private.chat_flags(a,o);
 if p_action='chat_contacts' then
  q=lower(left(trim(coalesce(p_data->>'q','')),100));after_code=coalesce(p_data->>'after','');
  return (select jsonb_build_object('flags',flags,'rows',coalesce(jsonb_agg(to_jsonb(z) order by z.employee_code),'[]'::jsonb),'next',case when count(*)=50 then max(z.employee_code) end)
  from (select m.id,m.name,m.employee_code,m.department,m.designation,
   th.id thread_id,th.status,th.updated_at,th.sender_id,th.recipient_id,th.blocked_by
   from public.inlist_v2_members m left join public.inlist_v2_threads th on th.org_id=p_org and least(th.sender_id,th.recipient_id)=least(a.id,m.id) and greatest(th.sender_id,th.recipient_id)=greatest(a.id,m.id)
   where m.org_id=p_org and m.id<>a.id and m.employee_code>after_code and inlist_v2_private.chat_allowed(m,o,'chat')
   and (q='' or strpos(lower(m.employee_code||' '||m.name),q)>0)
   order by m.employee_code limit 50)z);
 end if;
 if p_action='thread_request' then
  if not inlist_v2_private.chat_allowed(a,o,'request') then raise exception 'Chat requests disabled';end if;
  mid=(p_data->>'member_id')::uuid;
  select * into b from public.inlist_v2_members where org_id=p_org and id=mid and id<>a.id;
  if not found or not inlist_v2_private.chat_allowed(b,o,'chat') then raise exception 'Recipient unavailable';end if;
  insert into public.inlist_v2_threads(org_id,sender_id,recipient_id) values(p_org,a.id,b.id) on conflict do nothing returning id into tid;
  if tid is not null then perform inlist_v2_private.notify(p_org,b.id,'Chat request','A colleague wants to connect');
   insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'thread_request',tid,'{}');else
   select id into tid from public.inlist_v2_threads where org_id=p_org and least(sender_id,recipient_id)=least(a.id,b.id) and greatest(sender_id,recipient_id)=greatest(a.id,b.id);
   if tid is null then raise exception 'Conversation unavailable';end if;
  end if;
  return jsonb_build_object('ok',true,'id',tid);
 end if;
 tid=(p_data->>'thread_id')::uuid;
 -- Participant-only reads and writes; lock per conversation for mutation.
 if p_action in ('messages','chat_poll') then
  select * into t from public.inlist_v2_threads where org_id=p_org and id=tid and a.id in(sender_id,recipient_id);
 else
  select * into t from public.inlist_v2_threads where org_id=p_org and id=tid and a.id in(sender_id,recipient_id) for update;
 end if;
 if not found then raise exception 'Conversation access denied';end if;
 select * into b from public.inlist_v2_members where org_id=p_org and id=case when t.sender_id=a.id then t.recipient_id else t.sender_id end;
 peer_ok=inlist_v2_private.chat_allowed(b,o,'chat');
 if p_action in ('messages','chat_poll') then
  ts=nullif(p_data->>'before_time','')::timestamptz;
  if p_action='messages' then limit_rows=100;end if;
  select md5(coalesce(string_agg(z.id::text||':'||coalesce(z.deleted_at::text,''),',' order by z.created_at,z.id),'')) into tag from (
   select m.id,m.created_at,m.deleted_at from public.inlist_v2_messages m where m.thread_id=t.id and not a.id=any(m.hidden_by)
   and (ts is null or (m.created_at,m.id)<(ts,(p_data->>'before_id')::uuid)) order by m.created_at desc,m.id desc limit limit_rows)z;
  if p_action='chat_poll' and ts is null and p_data->>'tag'=tag then rows=null;else
  select coalesce(jsonb_agg(to_jsonb(z) order by z.created_at,z.id),'[]'::jsonb) into rows from (
   select m.id,m.sender_id,case when m.deleted_at is null then m.body else 'Message deleted' end body,case when m.deleted_at is null then m.image_b64 end image_b64,m.created_at,m.deleted_at
   from public.inlist_v2_messages m where m.thread_id=t.id and not a.id=any(m.hidden_by)
   and (ts is null or (m.created_at,m.id)<(ts,(p_data->>'before_id')::uuid))
   order by m.created_at desc,m.id desc limit limit_rows)z;end if;
  return jsonb_build_object('messages',rows,'tag',tag,'flags',flags,'thread',jsonb_build_object('id',t.id,'status',t.status,'blocked_by',t.blocked_by,'sender_id',t.sender_id,'recipient_id',t.recipient_id),'peer_available',peer_ok,
   'typing',peer_ok and t.status='accepted' and coalesce(case when t.sender_id=a.id then t.recipient_typing_until else t.sender_typing_until end>clock_timestamp(),false));
 end if;
 if p_action='thread_decide' then
  st=p_data->>'status';
  if st='blocked' then
   if not inlist_v2_private.chat_allowed(a,o,'block') then raise exception 'Block permission disabled';end if;
   if t.status='blocked' then raise exception 'Already blocked';end if;
   update public.inlist_v2_threads set status='blocked',previous_status=t.status,blocked_by=a.id,updated_at=now(),sender_typing_until=null,recipient_typing_until=null where id=t.id;
  elsif t.status='blocked' and t.blocked_by=a.id and st='accepted' then
   if not inlist_v2_private.chat_allowed(a,o,'block') then raise exception 'Block permission disabled';end if;
   update public.inlist_v2_threads set status=coalesce(t.previous_status,'requested'),blocked_by=null,previous_status=null,updated_at=now() where id=t.id;
  elsif t.status='requested' and a.id=t.recipient_id and st in ('accepted','rejected') then
   if not peer_ok then raise exception 'Recipient unavailable';end if;
   update public.inlist_v2_threads set status=st,updated_at=now() where id=t.id;
  else raise exception 'Invalid chat action';end if;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'thread_decide',t.id,jsonb_build_object('status',st));
 elsif p_action in ('message_send','chat_typing') then
  if not peer_ok or t.status<>'accepted' or not inlist_v2_private.chat_allowed(a,o,'send') then raise exception 'Messaging unavailable';end if;
  if p_action='chat_typing' then
   if t.sender_id=a.id then update public.inlist_v2_threads set sender_typing_until=case when p_data->'typing'='true'::jsonb then clock_timestamp()+interval '5 seconds' end where id=t.id;else
    update public.inlist_v2_threads set recipient_typing_until=case when p_data->'typing'='true'::jsonb then clock_timestamp()+interval '5 seconds' end where id=t.id;end if;
  else
   image=nullif(p_data->>'image','');body=left(coalesce(p_data->>'body',''),4000);
   if image is not null and (not inlist_v2_private.chat_allowed(a,o,'upload') or length(image)>1400000 or image !~ '^[A-Za-z0-9+/]+={0,2}$' or image !~ '^(iVBORw0KGgo|/9j/|UklGR)') then raise exception 'Image upload unavailable or invalid';end if;
   if trim(body)='' and image is null then raise exception 'Message required';end if;
   insert into public.inlist_v2_messages(thread_id,sender_id,body,image_b64) values(t.id,a.id,body,image) returning id into msg;
   insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'message_send',msg,jsonb_build_object('thread_id',t.id));
   update public.inlist_v2_threads set updated_at=now(),sender_typing_until=case when sender_id=a.id then null else sender_typing_until end,recipient_typing_until=case when recipient_id=a.id then null else recipient_typing_until end where id=t.id;
  end if;
 elsif p_action in ('message_delete','chat_clear') then
  if not inlist_v2_private.chat_allowed(a,o,'delete') then raise exception 'Delete permission disabled';end if;
  if p_action='chat_clear' then
   if p_data->'confirmed' is distinct from 'true'::jsonb then raise exception 'Confirm clear chat';end if;
   update public.inlist_v2_messages set hidden_by=array_append(hidden_by,a.id) where thread_id=t.id and not a.id=any(hidden_by);
  else
   msg=(p_data->>'id')::uuid;mode=coalesce(p_data->>'mode','everyone');
   if mode='everyone' then
    update public.inlist_v2_messages set deleted_at=clock_timestamp() where thread_id=t.id and id=msg and sender_id=a.id and created_at>clock_timestamp()-interval '5 minutes' and deleted_at is null;
   elsif mode='me' then
    update public.inlist_v2_messages set hidden_by=array_append(hidden_by,a.id) where thread_id=t.id and id=msg and not a.id=any(hidden_by);
   else raise exception 'Invalid deletion mode';end if;
   if not found then raise exception 'Delete unavailable or five-minute window ended';end if;
  end if;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),p_action,coalesce(msg,t.id),jsonb_build_object('mode',coalesce(mode,'me'),'thread_id',t.id));
 else raise exception 'Unknown chat action';end if;
 return jsonb_build_object('ok',true,'id',msg);
end $$;
revoke all on function inlist_v2_private.chat_act(uuid,text,jsonb) from public,anon,authenticated;

-- Master-only settings and restoration. No plaintext is returned by the restoration list.
create function public.inlist_v2_chat_admin(p_org uuid,p_action text,p_data jsonb default '{}')
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.inlist_v2_organizations%rowtype;a public.inlist_v2_members%rowtype;k text;mode text;reason text;mid uuid;tid uuid;msg uuid;q text;cursor_code text;enabled boolean;n int;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null or not coalesce(inlist_v2_private.is_verified_developer(),false) then raise exception 'Master Developer required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org and archived_at is null;
 if not found then raise exception 'Company unavailable';end if;
 if p_action='status' then return jsonb_build_object('policy',o.chat_policy,'company_chat','chat'=any(o.features));end if;
 if p_action='staff' then
  q=lower(left(trim(coalesce(p_data->>'q','')),100));cursor_code=coalesce(p_data->>'after','');
  return (select jsonb_build_object('rows',coalesce(jsonb_agg(to_jsonb(z) order by z.employee_code),'[]'::jsonb),'next',case when count(*)=50 then max(z.employee_code) end) from (
   select m.id,m.name,m.employee_code,m.role,m.chat_overrides,inlist_v2_private.chat_flags(m,o) flags from public.inlist_v2_members m where m.org_id=p_org and m.staff_trashed_at is null and m.employee_code>cursor_code and(q='' or strpos(lower(m.employee_code||' '||m.name),q)>0) order by m.employee_code limit 50)z);
 end if;
 reason=trim(coalesce(p_data->>'reason',''));if length(reason) not between 3 and 500 then raise exception 'Audit reason required';end if;
 if p_action in ('save_all','save_staff') then
  k=p_data->>'key';if k is null or k not in ('chat','upload','delete','block','request','send') then raise exception 'Invalid permission';end if;
  select * into o from public.inlist_v2_organizations where id=p_org and archived_at is null for update;
  if not found then raise exception 'Company unavailable';end if;
  if p_action='save_all' then
   if jsonb_typeof(p_data->'enabled') is distinct from 'boolean' or p_data->'confirmed' is distinct from 'true'::jsonb then raise exception 'Confirm all staff';end if;
   enabled=(p_data->>'enabled')::boolean;
   update public.inlist_v2_organizations set chat_policy=jsonb_set(chat_policy,array[k],to_jsonb(enabled)) where id=p_org;
   update public.inlist_v2_members set chat_overrides=chat_overrides-k where org_id=p_org and chat_overrides ? k;
  else
   mode=p_data->>'mode';if mode is null or mode not in ('allow','deny','inherit') then raise exception 'Invalid mode';end if;
   mid=(p_data->>'member_id')::uuid;
   update public.inlist_v2_members set chat_overrides=case when mode='inherit' then chat_overrides-k else jsonb_set(chat_overrides,array[k],to_jsonb(mode='allow')) end where org_id=p_org and id=mid and staff_trashed_at is null;
   if not found then raise exception 'Unknown employee';end if;
  end if;
 elsif p_action='trash_threads' then
  q=lower(left(trim(coalesce(p_data->>'q','')),100));
  insert into public.inlist_v2_audit(org_id,actor,action,details) values(p_org,auth.uid(),'chat_trash_list',jsonb_build_object('reason',reason));
  return (select jsonb_build_object('rows',coalesce(jsonb_agg(to_jsonb(z) order by z.updated_at desc),'[]'::jsonb)) from (
   select t.id,t.updated_at,a1.name sender,a1.employee_code sender_code,a2.name recipient,a2.employee_code recipient_code,
    (select count(*) from public.inlist_v2_messages m where m.thread_id=t.id and (m.deleted_at is not null or cardinality(m.hidden_by)>0)) deleted_count
   from public.inlist_v2_threads t join public.inlist_v2_members a1 on a1.id=t.sender_id and a1.org_id=p_org join public.inlist_v2_members a2 on a2.id=t.recipient_id and a2.org_id=p_org
   where t.org_id=p_org and (q='' or strpos(lower(a1.name||' '||a1.employee_code||' '||a2.name||' '||a2.employee_code),q)>0)
   and exists(select from public.inlist_v2_messages m where m.thread_id=t.id and (m.deleted_at is not null or cardinality(m.hidden_by)>0))
   order by t.updated_at desc limit 100)z);
 elsif p_action='trash_messages' then
  tid=(p_data->>'thread_id')::uuid;
  if not exists(select from public.inlist_v2_threads t where t.id=tid and t.org_id=p_org) then raise exception 'Conversation unavailable';end if;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'chat_trash_view',tid,jsonb_build_object('reason',reason));
  return (select jsonb_build_object('rows',coalesce(jsonb_agg(to_jsonb(z) order by z.created_at desc),'[]'::jsonb)) from (
    select m.id,m.created_at,m.deleted_at,cardinality(m.hidden_by) hidden_count,m.sender_id,mb.name sender,(nullif(m.body,'') is not null or m.image_b64 is not null) recoverable
    from public.inlist_v2_messages m join public.inlist_v2_members mb on mb.id=m.sender_id and mb.org_id=p_org where m.thread_id=tid and (m.deleted_at is not null or cardinality(m.hidden_by)>0) order by m.created_at desc limit 100)z);
 elsif p_action in ('restore_message','restore_chat') then
  tid=(p_data->>'thread_id')::uuid;msg=nullif(p_data->>'id','')::uuid;
  if p_data->'confirmed' is distinct from 'true'::jsonb then raise exception 'Confirm restore';end if;
  perform 1 from public.inlist_v2_threads where id=tid and org_id=p_org for update;
  if not found then raise exception 'Conversation unavailable';end if;
  update public.inlist_v2_messages set deleted_at=null,hidden_by='{}' where thread_id=tid and (p_action='restore_chat' or id=msg) and (deleted_at is not null or cardinality(hidden_by)>0) and (nullif(body,'') is not null or image_b64 is not null);
  get diagnostics n=row_count;if n=0 then raise exception 'No retained deleted messages to restore';end if;
 else raise exception 'Unknown chat admin action';end if;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'chat_admin:'||p_action,coalesce(msg,tid,mid,p_org),jsonb_build_object('key',k,'mode',mode,'enabled',enabled,'reason',reason,'restored',n));
 return jsonb_build_object('ok',true,'restored',n);
end $$;
revoke all on function public.inlist_v2_chat_admin(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_chat_admin(uuid,text,jsonb) to authenticated;

-- Replace the old API branches as well, so cached clients cannot bypass controls.
do $patch$
declare src text; modified text; lo int; hi int;
begin
 src=pg_get_functiondef('public.inlist_v2_action(text,uuid,jsonb)'::regprocedure);
 lo=strpos(src,'elsif p_action=''thread_request'' then');
 hi=strpos(src,'elsif p_action=''notification_list'' then');
 if lo=0 or hi<=lo then raise exception 'Expected legacy chat branch unavailable';end if;
 modified=substring(src from 1 for lo-1)||$new$elsif p_action in ('thread_request','thread_decide','messages','message_send','message_delete','chat_contacts','chat_poll','chat_typing','chat_clear') then
 return inlist_v2_private.chat_act(p_org,p_action,p_data);
 $new$||substring(src from hi);
 execute modified;
 src=pg_get_functiondef('public.inlist_v2_snapshot(uuid)'::regprocedure);
 modified=replace(src,$old$'threads',coalesce((select jsonb_agg(t order by t.updated_at desc) from public.inlist_v2_threads t where t.org_id=p_org and a.id in(t.sender_id,t.recipient_id)),'[]'),$old$,$new$'chat_permissions',inlist_v2_private.chat_flags(a,o),'threads',coalesce((select jsonb_agg(t order by t.updated_at desc) from (select id,org_id,sender_id,recipient_id,status,blocked_by,created_at,updated_at,previous_status from public.inlist_v2_threads where org_id=p_org and a.id in(sender_id,recipient_id) and inlist_v2_private.chat_allowed(a,o,'chat') order by updated_at desc limit 100) t),'[]'),$new$);
 if modified=src then raise exception 'Expected snapshot chat branch unavailable';end if;execute modified;
end $patch$;
