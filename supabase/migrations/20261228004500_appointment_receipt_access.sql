-- A letter-level grant releases a reviewed draft, freezing it as issued.
-- Legacy letters and signed receipts are not rewritten. Legacy issued grants
-- (NULL) continue to follow the existing member permission.
alter table inlist_v2_private.appointment_letters
 add column if not exists view_enabled boolean,
 add column if not exists view_enabled_before_trash boolean,
 add column if not exists receipt_kind text;
alter table inlist_v2_private.appointment_letters alter column view_enabled set default false;
alter table inlist_v2_private.appointment_letters alter column receipt_kind set default 'receipt_only';

create or replace function inlist_v2_private.appointment_has_received(p_org uuid,p_member uuid)
returns boolean language sql stable set search_path='' as $$
 select exists(select from inlist_v2_private.appointment_letters l where l.org_id=p_org and l.member_id=p_member and l.state='accepted' and l.deleted_at is null)
$$;
create or replace function inlist_v2_private.appointment_receipt_statement() returns text language sql immutable set search_path='' as $$
 select 'I acknowledge delivery of this exact issued appointment letter and confirm this is my own drawn signature. This acknowledges receipt only; it does not express acceptance of unread terms.'
$$;
-- Guard every Owner/member-permission path, not merely the Appointment UI.
-- Developer can trash a received letter first; other received letters are kept accessible.
create or replace function inlist_v2_private.appointment_received_permission_guard() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if not new.appointment_access and old.appointment_access and inlist_v2_private.appointment_has_received(old.org_id,old.id) then
  raise exception 'Received appointment letter access is locked. Only Developer can move the received letter to Trash.';
 end if;
 return new;
end $$;
revoke all on function inlist_v2_private.appointment_has_received(uuid,uuid),inlist_v2_private.appointment_receipt_statement(),inlist_v2_private.appointment_received_permission_guard() from public,anon,authenticated;
create trigger inlist_v2_appointment_received_lock before update of appointment_access on public.inlist_v2_members
for each row execute function inlist_v2_private.appointment_received_permission_guard();

do $patch$
declare src text;modified text;
begin
 src=pg_get_functiondef('public.inlist_v2_appointment_center(uuid,text,jsonb)'::regprocedure);
 modified=replace(src,$old$e text;own boolean;view_allowed boolean;target uuid;$old$,$new$e text;own boolean;view_allowed boolean;unsigned_allowed boolean;received_locked boolean;cutoff timestamptz;bulk_count int;bulk_remaining int;include_drafts boolean;item record;prior_view boolean;target uuid;$new$);
 if src=modified then raise exception 'Expected appointment declarations missing';end if;src=modified;
 modified=replace(src,$old$own=a.role='owner';view_allowed=o.appointment_center_enabled and a.appointment_access;
 if p_action='capabilities' then return jsonb_build_object('owner',own,'enabled',o.appointment_center_enabled,'view',view_allowed,'company',o.name,'company_type',o.org_type);end if;$old$,$new$own=a.role='owner';unsigned_allowed=o.appointment_center_enabled and a.appointment_access;
 received_locked=inlist_v2_private.appointment_has_received(p_org,a.id);view_allowed=unsigned_allowed or received_locked;
 if p_action='capabilities' then return jsonb_build_object('owner',own,'enabled',o.appointment_center_enabled,'view',view_allowed,'received_locked',received_locked,'company',o.name,'company_type',o.org_type);end if;
 if p_action in ('settings','permission','draft_save','issue','accept','revoke','letter_permission','bulk_permission') then
  perform pg_advisory_xact_lock(hashtextextended('appointment-access:'||p_org::text,0));
  -- Refresh after a concurrent capability/receipt change.
  select * into a from public.inlist_v2_members where org_id=p_org and id=a.id and enabled and not suspended;
  if not found then raise exception 'Organization access denied';end if;
  select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;
  if not found or not 'appointment'=any(o.features) or not inlist_v2_private.member_feature_allowed(a,'appointment') then raise exception 'Appointment Center module unavailable';end if;
  unsigned_allowed=o.appointment_center_enabled and a.appointment_access;received_locked=inlist_v2_private.appointment_has_received(p_org,a.id);view_allowed=unsigned_allowed or received_locked;
 end if;$new$);
 if src=modified then raise exception 'Expected appointment capability source missing';end if;src=modified;

 -- Bulk release is explicitly confirmed, limited to records reviewed at the captured cut-off,
 -- and bounded per RPC. Received letters are never revoked by an Owner bulk action.
 modified=replace(src,$old$ elsif p_action='staff' then
  if not own then raise exception 'Owner required';end if;q=left(trim(coalesce(p_data->>'q','')),100);$old$,$new$ elsif p_action='bulk_preview' then
  if not own then raise exception 'Owner required';end if;
  return (select jsonb_build_object('cutoff',clock_timestamp(),'center_enabled',o.appointment_center_enabled,'drafts',count(*) filter(where ll.state='draft'),'unsigned_hidden',count(*) filter(where ll.state='issued' and not (mm.appointment_access and coalesce(ll.view_enabled,true))),'unsigned_visible',count(*) filter(where ll.state='issued' and mm.appointment_access and coalesce(ll.view_enabled,true)),'received_locked',count(*) filter(where ll.state='accepted'))
   from inlist_v2_private.appointment_letters ll join public.inlist_v2_members mm on mm.org_id=ll.org_id and mm.id=ll.member_id
   where ll.org_id=p_org and ll.deleted_at is null and mm.enabled and not mm.suspended and mm.role<>'owner');
 elsif p_action='bulk_permission' then
  if not own or not coalesce((p_data->>'confirmed')::boolean,false) or jsonb_typeof(p_data->'enabled') is distinct from 'boolean' then raise exception 'Owner and explicit reviewed confirmation required';end if;
  allow=(p_data->>'enabled')::boolean;include_drafts=coalesce((p_data->>'include_drafts')::boolean,false);cutoff=(p_data->>'cutoff')::timestamptz;
  if cutoff is null or cutoff>clock_timestamp() or cutoff<now()-interval '30 minutes' then raise exception 'Refresh bulk preview before applying';end if;
  if allow and not o.appointment_center_enabled then raise exception 'Enable Appointment Center before releasing letters';end if;
  bulk_count=0;
  for item in select ll.id,ll.version,ll.state from inlist_v2_private.appointment_letters ll join public.inlist_v2_members mm on mm.org_id=ll.org_id and mm.id=ll.member_id
    where ll.org_id=p_org and ll.deleted_at is null and ll.updated_at<=cutoff and mm.enabled and not mm.suspended and mm.role<>'owner'
    and (allow and (include_drafts and ll.state='draft' or ll.state='issued' and not (mm.appointment_access and coalesce(ll.view_enabled,true)))
      or not allow and ll.state='issued' and mm.appointment_access and coalesce(ll.view_enabled,true))
    order by ll.member_id,ll.id limit 50 loop
    perform public.inlist_v2_appointment_center(p_org,'letter_permission',jsonb_build_object('id',item.id,'version',item.version,'enabled',allow,'confirmed',true));bulk_count=bulk_count+1;
  end loop;
  select count(*)::int into bulk_remaining from inlist_v2_private.appointment_letters ll join public.inlist_v2_members mm on mm.org_id=ll.org_id and mm.id=ll.member_id
    where ll.org_id=p_org and ll.deleted_at is null and ll.updated_at<=cutoff and mm.enabled and not mm.suspended and mm.role<>'owner'
    and (allow and (include_drafts and ll.state='draft' or ll.state='issued' and not (mm.appointment_access and coalesce(ll.view_enabled,true)))
      or not allow and ll.state='issued' and mm.appointment_access and coalesce(ll.view_enabled,true));
  return jsonb_build_object('changed',bulk_count,'remaining',bulk_remaining);
 elsif p_action='staff' then
  if not own then raise exception 'Owner required';end if;q=left(trim(coalesce(p_data->>'q','')),100);$new$);
 if src=modified then raise exception 'Expected appointment bulk insertion point missing';end if;src=modified;
 modified=replace(src,$old$mm.appointment_access,mm.enabled,mm.suspended
    from public.inlist_v2_members mm$old$,$new$mm.appointment_access,mm.enabled,mm.suspended,inlist_v2_private.appointment_has_received(p_org,mm.id) received_locked
    from public.inlist_v2_members mm$new$);
 if src=modified then raise exception 'Expected staff permission list source missing';end if;src=modified;
 modified=replace(src,$old$   allow=(p_data->>'enabled')::boolean;
   if allow and (not m.enabled or m.suspended) then raise exception 'Employee is inactive';end if;
   select appointment_access into old_access from public.inlist_v2_members where org_id=p_org and id=target for update;
   update public.inlist_v2_members set appointment_access=allow where org_id=p_org and id=target;$old$,$new$   allow=(p_data->>'enabled')::boolean;
   if allow and (not m.enabled or m.suspended) then raise exception 'Employee is inactive';end if;
   if not allow and inlist_v2_private.appointment_has_received(p_org,target) then raise exception 'Received letter permission is locked. Developer must trash the received letter first.';end if;
   select appointment_access into old_access from public.inlist_v2_members where org_id=p_org and id=target for update;
   update public.inlist_v2_members set appointment_access=allow where org_id=p_org and id=target;
   update inlist_v2_private.appointment_letters set view_enabled=allow,updated_at=now() where org_id=p_org and member_id=target and deleted_at is null and state='issued' and view_enabled is distinct from allow;$new$);
 if src=modified then raise exception 'Expected individual permission source missing';end if;src=modified;
 modified=replace(src,$old$'gross',salary,'appointment_access',m.appointment_access,'company'$old$,$new$'gross',salary,'appointment_access',m.appointment_access,'received_locked',inlist_v2_private.appointment_has_received(p_org,m.id),'company'$new$);
 if src=modified then raise exception 'Expected staff detail source missing';end if;src=modified;

 modified=replace(src,$old$'acceptance_text','I have read, understood and accepted the terms and conditions of this appointment letter. I acknowledge receipt of this exact issued version and agree to comply with the applicable organization policies and lawful instructions.',$old$,$new$'acceptance_text',inlist_v2_private.appointment_receipt_statement(),$new$);
 if src=modified then raise exception 'Expected draft statement source missing';end if;src=modified;
 modified=replace(src,$old$ll.payload->>'monthly_gross' monthly_gross
    from inlist_v2_private.appointment_letters ll where ll.org_id=p_org and ll.deleted_at is null and (own or ll.member_id=a.id and ll.state in ('issued','accepted'))$old$,$new$case when own or ll.state='accepted' then ll.payload->>'monthly_gross' end monthly_gross,
     case when ll.state='accepted' then true when ll.state='issued' then coalesce(ll.view_enabled,true) and exists(select from public.inlist_v2_members mm where mm.org_id=ll.org_id and mm.id=ll.member_id and mm.appointment_access) else false end view_enabled,
     ll.state='accepted' received_locked
    from inlist_v2_private.appointment_letters ll where ll.org_id=p_org and ll.deleted_at is null and (own or ll.member_id=a.id and (ll.state='accepted' or ll.state='issued' and unsigned_allowed and coalesce(ll.view_enabled,true)))$new$);
 if src=modified then raise exception 'Expected appointment list gate source missing';end if;src=modified;
 modified=replace(src,$old$if p_action not in ('get','pdf','issue','accept','revoke') then raise exception 'Unknown appointment action';end if;
 select * into l from inlist_v2_private.appointment_letters where org_id=p_org and id=(p_data->>'id')::uuid and deleted_at is null and (own or member_id=a.id and state in ('issued','accepted')) for update;$old$,$new$if p_action not in ('get','pdf','issue','accept','revoke','letter_permission') then raise exception 'Unknown appointment action';end if;
 select * into l from inlist_v2_private.appointment_letters where org_id=p_org and id=(p_data->>'id')::uuid and deleted_at is null
 and (own or member_id=a.id and (state='accepted' or state='issued' and unsigned_allowed and coalesce(view_enabled,true))) for update;$new$);
 if src=modified then raise exception 'Expected letter access gate source missing';end if;src=modified;

 modified=replace(src,$old$ if p_action='get' then return to_jsonb(l)-'created_by'-'issued_by'-'accepted_by';end if;$old$,$new$ if p_action='get' then
  if not own and l.state='issued' then
   return (to_jsonb(l)-'created_by'-'issued_by'-'accepted_by'-'payload'-'signature'-'receipt_hash'-'deleted_by'-'delete_reason')
    ||jsonb_build_object('receipt_required',true,'payload',jsonb_build_object('employee_name',l.payload->>'employee_name','employee_code',l.payload->>'employee_code','company',l.payload->>'company','position',l.payload->>'position','effective_date',l.payload->>'effective_date','letter_date',l.payload->>'letter_date'),'receipt_statement',inlist_v2_private.appointment_receipt_statement());
  end if;
  prior_view=l.state='accepted' or l.state='issued' and coalesce(l.view_enabled,true) and exists(select from public.inlist_v2_members mm where mm.org_id=p_org and mm.id=l.member_id and mm.appointment_access);
  return (to_jsonb(l)-'created_by'-'issued_by'-'accepted_by')||jsonb_build_object('view_enabled',prior_view,'received_locked',l.state='accepted');
 end if;
 if p_action='letter_permission' then
  if not own or jsonb_typeof(p_data->'enabled') is distinct from 'boolean' or not coalesce((p_data->>'confirmed')::boolean,false) then raise exception 'Owner confirmed permission required';end if;
  allow=(p_data->>'enabled')::boolean;
  if l.state='accepted' then
   if not allow then raise exception 'Received letter is locked. Developer must move it to Trash first.';end if;return jsonb_build_object('ok',true);
  end if;
  if l.state='revoked' then raise exception 'Revoked letter is not available';end if;
  if l.version is distinct from (p_data->>'version')::int then raise exception 'Letter changed; reopen and review';end if;
  if l.state='draft' then
   if not allow then return jsonb_build_object('ok',true);end if;
   -- Reuse the existing atomic issue path to freeze the reviewed draft before exposure.
   return public.inlist_v2_appointment_center(p_org,'issue',jsonb_build_object('id',l.id,'version',l.version,'confirmed',true,'enable_staff',true));
  end if;
  select * into m from public.inlist_v2_members where org_id=p_org and id=l.member_id for update;
  if not found then raise exception 'Employee unavailable';end if;
  if allow and (not o.appointment_center_enabled or not m.enabled or m.suspended) then raise exception 'Enable the Center and select an active employee';end if;
  prior_view=coalesce(l.view_enabled,true) and m.appointment_access;
  if allow then update public.inlist_v2_members set appointment_access=true where org_id=p_org and id=l.member_id;end if;
  update inlist_v2_private.appointment_letters set view_enabled=allow,updated_at=now() where id=l.id;
  if not allow and not inlist_v2_private.appointment_has_received(p_org,l.member_id) and not exists(select from inlist_v2_private.appointment_letters ql where ql.org_id=p_org and ql.member_id=l.member_id and ql.deleted_at is null and ql.state='issued' and coalesce(ql.view_enabled,true)) then
   update public.inlist_v2_members set appointment_access=false where org_id=p_org and id=l.member_id;
  end if;
  insert into inlist_v2_private.appointment_audit(org_id,member_id,letter_id,actor,action,letter_hash,details) values(p_org,l.member_id,l.id,auth.uid(),'letter_view_permission',l.letter_hash,jsonb_build_object('enabled',allow));
  if allow and not prior_view then perform inlist_v2_private.notify(p_org,l.member_id,'Appointment letter available','Open Appointment Letters and draw your receipt signature to open the letter.');end if;
  return jsonb_build_object('ok',true);
 end if;$new$);
 if src=modified then raise exception 'Expected get/individual view permission source missing';end if;src=modified;

 modified=replace(src,$old$ts=now();h=encode(extensions.digest(convert_to(jsonb_build_object('letter_id',l.id,'reference',l.reference,'version',l.version,'payload',l.payload,'issued_at',ts)::text,'UTF8'),'sha256'),'hex');
  update inlist_v2_private.appointment_letters set state='issued',issued_at=ts,issued_by=auth.uid(),letter_hash=h,updated_at=ts where id=l.id;$old$,$new$l.payload=jsonb_set(l.payload,'{acceptance_text}',to_jsonb(inlist_v2_private.appointment_receipt_statement()));
  ts=now();h=encode(extensions.digest(convert_to(jsonb_build_object('letter_id',l.id,'reference',l.reference,'version',l.version,'payload',l.payload,'issued_at',ts)::text,'UTF8'),'sha256'),'hex');
  update inlist_v2_private.appointment_letters set state='issued',payload=l.payload,receipt_kind='receipt_only',view_enabled=coalesce((p_data->>'enable_staff')::boolean,false),issued_at=ts,issued_by=auth.uid(),letter_hash=h,updated_at=ts where id=l.id;$new$);
 if src=modified then raise exception 'Expected issue freeze source missing';end if;src=modified;
 modified=replace(src,$old$if m.appointment_access then perform inlist_v2_private.notify(p_org,l.member_id,'Appointment letter issued','Open Appointment Letters to read and digitally acknowledge receipt.');end if;$old$,$new$if coalesce((p_data->>'enable_staff')::boolean,false) then perform inlist_v2_private.notify(p_org,l.member_id,'Appointment letter issued','Open Appointment Letters and draw your receipt signature to open the letter.');end if;$new$);
 if src=modified then raise exception 'Expected issue notification source missing';end if;src=modified;

 modified=replace(src,$old$h=encode(extensions.digest(convert_to(jsonb_build_object('letter_hash',l.letter_hash,'signer',auth.uid(),'accepted_at',ts,'signature',sig)::text,'UTF8'),'sha256'),'hex');
  update inlist_v2_private.appointment_letters set state='accepted',accepted_by=auth.uid(),accepted_at=ts,signature=sig,receipt_hash=h,updated_at=ts where id=l.id;$old$,$new$h=encode(extensions.digest(convert_to(jsonb_build_object('letter_hash',l.letter_hash,'signer',auth.uid(),'accepted_at',ts,'signature',sig,'receipt_kind','receipt_only','receipt_statement',inlist_v2_private.appointment_receipt_statement())::text,'UTF8'),'sha256'),'hex');
  update inlist_v2_private.appointment_letters set state='accepted',view_enabled=true,receipt_kind='receipt_only',accepted_by=auth.uid(),accepted_at=ts,signature=sig,receipt_hash=h,updated_at=ts where id=l.id;
  update public.inlist_v2_members set appointment_access=true where org_id=p_org and id=a.id;$new$);
 if src=modified then raise exception 'Expected receipt signature freeze source missing';end if;src=modified;
 modified=replace(src,$old$jsonb_build_object('receipt_hash',h,'accepted_at',ts)$old$,$new$jsonb_build_object('receipt_hash',h,'accepted_at',ts,'receipt_kind','receipt_only','receipt_statement',inlist_v2_private.appointment_receipt_statement())$new$);
 if src=modified then raise exception 'Expected receipt audit source missing';end if;src=modified;
 modified=replace(src,$old$') accepted '||l.reference||'. Open Appointment Center for signed receipt.'$old$,$new$') acknowledged receipt of '||l.reference||'. Open Appointment Center for the signed receipt.'$new$);
 if src=modified then raise exception 'Expected receipt notification wording source missing';end if;execute modified;

 src=pg_get_functiondef('public.inlist_v2_snapshot(uuid)'::regprocedure);
 modified=replace(src,$old$result=jsonb_build_object('me',to_jsonb(a),'org',to_jsonb(o),$old$,$new$result=jsonb_build_object('me',to_jsonb(a),'org',to_jsonb(o),'appointment_received_access',inlist_v2_private.appointment_has_received(p_org,a.id),$new$);
 if src=modified then raise exception 'Expected receipt navigation source missing';end if;execute modified;
end $patch$;

-- Trashing a signed letter is the only per-letter received-access revocation.
-- Store the previous visibility; restore retains the exact signed version.
do $patch$
declare src text;modified text;
begin
 src=pg_get_functiondef('public.inlist_v2_developer_appointment(uuid,text,jsonb)'::regprocedure);
 modified=replace(src,$old$ll.deleted_at,ll.delete_reason,ll.payload->>'employee_name' name$old$,$new$ll.deleted_at,ll.delete_reason,case when ll.deleted_at is not null then false when ll.state='accepted' then true when ll.state='issued' then coalesce(ll.view_enabled,true) and exists(select from public.inlist_v2_members m where m.org_id=ll.org_id and m.id=ll.member_id and m.appointment_access) else false end view_enabled,ll.payload->>'employee_name' name$new$);
 if src=modified then raise exception 'Expected Developer list grant field missing';end if;src=modified;
 modified=replace(src,$old$ select * into l from inlist_v2_private.appointment_letters where org_id=p_org and id=(p_data->>'id')::uuid for update;$old$,$new$ perform pg_advisory_xact_lock(hashtextextended('appointment-access:'||p_org::text,0));
 select * into l from inlist_v2_private.appointment_letters where org_id=p_org and id=(p_data->>'id')::uuid for update;$new$);
 if src=modified then raise exception 'Expected Developer lock source missing';end if;src=modified;
 modified=replace(src,$old$update inlist_v2_private.appointment_letters set deleted_at=now(),deleted_by=auth.uid(),delete_reason=why,updated_at=now() where id=l.id;$old$,$new$update inlist_v2_private.appointment_letters set deleted_at=now(),deleted_by=auth.uid(),delete_reason=why,
   view_enabled_before_trash=case when l.state='accepted' then true when l.state='issued' then coalesce(l.view_enabled,true) and exists(select from public.inlist_v2_members m where m.org_id=p_org and m.id=l.member_id and m.appointment_access) else false end,
   view_enabled=false,updated_at=now() where id=l.id;
  if not inlist_v2_private.appointment_has_received(p_org,l.member_id) and not exists(select from inlist_v2_private.appointment_letters z where z.org_id=p_org and z.member_id=l.member_id and z.deleted_at is null and z.state='issued' and coalesce(z.view_enabled,true)) then
   update public.inlist_v2_members set appointment_access=false where org_id=p_org and id=l.member_id;
  end if;$new$);
 if src=modified then raise exception 'Expected Developer trash source missing';end if;src=modified;
 modified=replace(src,$old$update inlist_v2_private.appointment_letters set deleted_at=null,deleted_by=null,delete_reason=null,updated_at=now() where id=l.id;$old$,$new$update inlist_v2_private.appointment_letters set deleted_at=null,deleted_by=null,delete_reason=null,view_enabled=case when l.state='accepted' then true else coalesce(l.view_enabled_before_trash,false) end,view_enabled_before_trash=null,updated_at=now() where id=l.id;
  if l.state='accepted' or l.state='issued' and coalesce(l.view_enabled_before_trash,false) then update public.inlist_v2_members set appointment_access=true where org_id=p_org and id=l.member_id;end if;$new$);
 if src=modified then raise exception 'Expected Developer restore source missing';end if;execute modified;
end $patch$;
