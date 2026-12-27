-- Detailed emails are restricted to the existing authorized workflow recipients.
-- Never copy free-text leave reasons, contact details, document contents or other sensitive fields to email.
create table if not exists inlist_v2_private.workflow_mail_scope (
 notification_id uuid primary key references public.inlist_v2_notifications(id) on delete cascade,
 subject_member_id uuid not null,
 request_id uuid,
 audience text not null check(audience in ('self','approval','partner'))
);
alter table inlist_v2_private.workflow_mail_scope enable row level security;
revoke all on inlist_v2_private.workflow_mail_scope from public,anon,authenticated;

create or replace function inlist_v2_private.workflow_actor_label(p_org uuid)
returns text language plpgsql stable set search_path='' as $$
declare s text;e text;
begin
 e=inlist_v2_private.verified_email();
 select concat(m.name,' (',case m.role when 'hr' then 'HR' else initcap(m.role) end,')') into s
 from public.inlist_v2_members m where m.org_id=p_org and m.auth_id=auth.uid() and m.email=e and m.enabled and not m.suspended;
 if s is not null then return s;end if;
 select concat(d.name,' (Regional Developer)') into s from inlist_v2_private.regional_developers d where d.email=e and d.enabled;
 if s is not null then return s;end if;
 if exists(select from public.inlist_v2_developers d where d.email=e and d.enabled) then return 'Master Developer';end if;
 return 'Authorized IN-LIST user';
end $$;

create or replace function inlist_v2_private.workflow_mail_scope_allowed(p_notification uuid)
returns boolean language plpgsql stable set search_path='' as $$
declare s inlist_v2_private.workflow_mail_scope%rowtype; n public.inlist_v2_notifications%rowtype;
 a public.inlist_v2_members%rowtype; subject public.inlist_v2_members%rowtype; o public.inlist_v2_organizations%rowtype;
begin
 select * into s from inlist_v2_private.workflow_mail_scope where notification_id=p_notification;
 if not found then return true;end if; -- Existing generic emails retain current policy.
 select * into n from public.inlist_v2_notifications where id=p_notification;
 select * into a from public.inlist_v2_members where id=n.member_id and org_id=n.org_id and enabled and not suspended;
 if not found then return false;end if;
 select * into o from public.inlist_v2_organizations where id=n.org_id and active and archived_at is null and suspended_at is null;
 if not found or not ('notifications'=any(o.features)) or not inlist_v2_private.member_feature_allowed(a,'notifications') then return false;end if;
 select * into subject from public.inlist_v2_members where id=s.subject_member_id and org_id=n.org_id;
 if not found then return false;end if;
 if s.audience='self' then return a.id=subject.id;end if;
 if s.audience='approval' then
  return a.id<>subject.id and inlist_v2_private.can_manage(a,subject,'approvals') and
   exists(select from public.inlist_v2_requests r where r.id=s.request_id and r.org_id=n.org_id and r.member_id=subject.id and
    (a.role='owner' or r.manager_id=a.id));
 end if;
 return a.id<>subject.id and exists(select from public.inlist_v2_requests r where r.id=s.request_id and r.org_id=n.org_id and r.member_id=subject.id and r.kind in ('swap','leave') and r.details->>'partner_id'=a.id::text);
end $$;

create or replace function inlist_v2_private.notify_workflow(p_org uuid,p_member uuid,p_subject_member uuid,p_request uuid,p_audience text,p_title text,p_body text,p_inapp text default null)
returns void language plpgsql security definer set search_path='' as $$
declare n uuid;e text;recipient_name text;company_name text;allow_mail boolean;
begin
 if p_member is null then return;end if;
 select m.email,m.name into e,recipient_name from public.inlist_v2_members m where m.id=p_member and m.org_id=p_org and m.enabled and not m.suspended;
 if not found or e is null then return;end if;
 insert into public.inlist_v2_notifications(org_id,member_id,title,body) values(p_org,p_member,p_title,coalesce(p_inapp,p_body)) returning id into n;
 insert into inlist_v2_private.workflow_mail_scope(notification_id,subject_member_id,request_id,audience) values(n,p_subject_member,p_request,p_audience);
 select o.name,o.developer_workflow_email_enabled and o.active and o.archived_at is null and o.suspended_at is null
 into company_name,allow_mail from public.inlist_v2_organizations o where o.id=p_org for share;
 if coalesce(allow_mail,false) and inlist_v2_private.workflow_mail_member_verified(p_org,p_member,e)
    and inlist_v2_private.workflow_mail_scope_allowed(n) then
  insert into public.inlist_v2_email_outbox(notification_id,recipient,subject,body)
  values(n,e,'IN-LIST: '||p_title,concat('Dear ',recipient_name,',',E'\n\n','Organization: ',company_name,E'\n',p_body,E'\n\n','Please sign in to IN-LIST to view the full update.'));
 end if;
end $$;

create or replace function inlist_v2_private.workflow_time(p_at timestamptz)
returns text language sql stable set search_path='' as $$
 select case when p_at is null then null else to_char(p_at at time zone 'Asia/Kolkata','DD-MM-YYYY HH12:MI AM')||' IST' end
$$;

create or replace function inlist_v2_private.workflow_roster_text(p_org uuid,p_member uuid,p_dates date[])
returns text language plpgsql stable set search_path='' as $$
declare rr public.inlist_v2_rosters%rowtype;line text;result text:='';block jsonb;blocks text;n int:=0;
begin
 for rr in select * from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=p_member and r.published and r.work_date=any(p_dates) order by r.work_date limit 32 loop
  n=n+1;if n>31 then return result||E'\nAdditional dates: open Shift Roster for full details.';end if;
  if rr.is_weekly_off then line='Weekly Off';
  elsif jsonb_typeof(rr.shift_blocks)='array' and jsonb_array_length(rr.shift_blocks)>0 then
   blocks='';
   for block in select value from jsonb_array_elements(rr.shift_blocks) loop
    blocks=concat_ws(E'\n  ',nullif(blocks,''),concat(coalesce(nullif(block->>'name',''),'Duty'),': ',
      inlist_v2_private.workflow_time((block->>'start_at')::timestamptz),' to ',inlist_v2_private.workflow_time((block->>'end_at')::timestamptz),
      case when nullif(block->>'place','') is not null then ' · Duty place: '||left(block->>'place',150) else '' end));
   end loop;
   line=blocks;
  else line=concat(rr.shift_name,': ',inlist_v2_private.workflow_time(rr.start_at),' to ',inlist_v2_private.workflow_time(rr.end_at));end if;
  result=concat_ws(E'\n',nullif(result,''),to_char(rr.work_date,'DD-MM-YYYY')||' · '||line);
 end loop;
 return coalesce(nullif(result,''),'Open Shift Roster to review the published duty.');
end $$;

create or replace function inlist_v2_private.workflow_roster_notice(p_org uuid,p_member uuid,p_dates date[],p_title text)
returns void language plpgsql set search_path='' as $$
declare body text;
begin
 body=concat('Updated by: ',inlist_v2_private.workflow_actor_label(p_org),E'\n','Updated at: ',inlist_v2_private.workflow_time(now()),E'\n\n','Published roster:',E'\n',inlist_v2_private.workflow_roster_text(p_org,p_member,p_dates));
 perform inlist_v2_private.notify_workflow(p_org,p_member,p_member,null,'self',p_title,body);
end $$;

create or replace function inlist_v2_private.workflow_request_notice(p_org uuid,p_recipient uuid,p_request uuid,p_event text)
returns void language plpgsql set search_path='' as $$
declare r public.inlist_v2_requests%rowtype; m public.inlist_v2_members%rowtype; label text; status_text text; title text; body text; audience text; kind_details text:=''; dates_text text; a text; dayj jsonb; lines text:=''; cnt int:=0; leave_label text;
begin
 select * into r from public.inlist_v2_requests where org_id=p_org and id=p_request;
 if not found then return;end if;
 select * into m from public.inlist_v2_members where org_id=p_org and id=r.member_id;
 if not found then return;end if;
 label=case r.kind when 'leave' then 'Leave' when 'overtime' then 'Overtime' when 'swap' then 'Shift change' when 'correction' then 'Miss punch' when 'co' then 'Comp-off' else 'Request' end;
 status_text=case r.status when 'manager_approved' then 'Manager approved — final approval pending' when 'approved' then 'Approved' when 'rejected' then 'Rejected' when 'cancelled' then 'Cancelled' else 'Pending' end;
 audience=case when p_event in ('submitted','decision') then 'self' when p_event='partner' then 'partner' else 'approval' end;
 title=case p_event when 'submitted' then label||' applied' when 'partner' then case when r.kind='swap' then 'Shift swap request' else 'Handover request' end when 'final' then label||' — Final approval pending' when 'decision' then label||' — '||status_text else label||' request pending' end;
 dates_text=to_char(r.start_date,'DD-MM-YYYY')||case when r.end_date is distinct from r.start_date and r.end_date is not null then ' to '||to_char(r.end_date,'DD-MM-YYYY') else '' end;
 a=inlist_v2_private.workflow_actor_label(p_org);
 -- Handover colleagues only need dates and requesting staff, not leave category/details.
 if audience<>'partner' then
  if r.kind='leave' then
   leave_label=case upper(coalesce(r.details->>'leave_type','')) when 'CL' then 'CL' when 'PL' then 'PL' when 'OL' then 'OL' when 'CO' then 'CO' when 'CO LEAVE' then 'CO Leave' when 'SICK LEAVE' then 'Sick Leave' when 'UNPAID LEAVE' then 'Unpaid Leave' else 'Other leave' end;
   kind_details=E'\nLeave type: '||leave_label||E'\nTotal calendar days: '||(coalesce(r.end_date,r.start_date)-r.start_date+1)::text;
  elsif r.kind='overtime' then
   kind_details=E'\nTotal overtime: '||coalesce((r.details->>'minutes')::int,0)||' minutes';
   if jsonb_typeof(r.details->'days')='array' then
    for dayj in select value from jsonb_array_elements(r.details->'days') limit 20 loop
     cnt=cnt+1;
     lines=concat_ws(E'\n',nullif(lines,''),concat(to_char((dayj->>'date')::date,'DD-MM-YYYY'),': ',coalesce((dayj->>'minutes')::int,0),' min',
       case when dayj->>'shift_start' is not null and dayj->>'shift_end' is not null then ' · Roster '||inlist_v2_private.workflow_time((dayj->>'shift_start')::timestamptz)||' to '||inlist_v2_private.workflow_time((dayj->>'shift_end')::timestamptz) else '' end));
    end loop;
    if lines<>'' then kind_details=kind_details||E'\n'||lines;end if;
   end if;
  elsif r.kind='swap' and r.status='approved' and p_event='decision' then
   kind_details=E'\nNew duty: '||inlist_v2_private.workflow_roster_text(p_org,r.member_id,array[r.start_date]);
  elsif r.kind='correction' then
   kind_details=E'\nPunch: '||upper(coalesce(r.details->>'punch_direction',''))||' · '||coalesce(inlist_v2_private.workflow_time((r.details->>'requested_at')::timestamptz),'View request');
  end if;
 end if;
 body=concat('Employee: ',m.name,' (',m.employee_code,')',E'\n','Request: ',label,E'\n','Date: ',dates_text,kind_details,E'\n','Status: ',status_text,E'\n',
  case when p_event in ('decision','final') then 'Reviewed by: ' else 'Submitted by: ' end,a,E'\n','Updated at: ',inlist_v2_private.workflow_time(now()));
 perform inlist_v2_private.notify_workflow(p_org,p_recipient,r.member_id,r.id,audience,title,body,
   case when audience='approval' then concat(body,E'\nReason: ',r.reason) else body end);
end $$;

-- Secure link resolution requires the same verified staff membership and notification permission as the inbox.
create or replace function public.inlist_v2_notification_link(p_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare n public.inlist_v2_notifications%rowtype;a public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;
begin
 select nn.* into n from public.inlist_v2_notifications nn join public.inlist_v2_members m on m.id=nn.member_id and m.org_id=nn.org_id
 where nn.id=p_id and m.auth_id=auth.uid() and m.email=inlist_v2_private.verified_email() and m.enabled and not m.suspended;
 if not found then raise exception 'Notification unavailable';end if;
 select * into a from public.inlist_v2_members where id=n.member_id and org_id=n.org_id;
 select * into o from public.inlist_v2_organizations where id=n.org_id and active and archived_at is null and suspended_at is null;
 if not found or not 'notifications'=any(o.features) or not inlist_v2_private.member_feature_allowed(a,'notifications') then raise exception 'Notification unavailable';end if;
 perform inlist_v2_private.assert_workspace_available(n.org_id);
 return jsonb_build_object('org_id',n.org_id,'notification',jsonb_build_object('id',n.id,'title',n.title,'body',n.body,'created_at',n.created_at,'read_at',n.read_at));
end $$;
revoke all on function public.inlist_v2_notification_link(uuid) from public,anon;
grant execute on function public.inlist_v2_notification_link(uuid) to authenticated;
revoke all on function inlist_v2_private.workflow_actor_label(uuid),inlist_v2_private.workflow_mail_scope_allowed(uuid),inlist_v2_private.workflow_time(timestamptz),inlist_v2_private.workflow_roster_text(uuid,uuid,date[]),inlist_v2_private.workflow_roster_notice(uuid,uuid,date[],text),inlist_v2_private.workflow_request_notice(uuid,uuid,uuid,text),inlist_v2_private.notify_workflow(uuid,uuid,uuid,uuid,text,text,text,text) from public,anon,authenticated;

-- Patch only exact, audited notification call sites; fail closed on source drift.
do $patch$
declare def text;olddef text;
begin
 def=pg_get_functiondef('public.inlist_v2_action(text,uuid,jsonb)'::regprocedure);
 olddef=def;
 def=replace(def,$old$ if coalesce((p_data->>'published')::boolean,true) then perform inlist_v2_private.notify(p_org,mid,'Roster updated','Your roster for '||d||' is updated'); end if;$old$,$new$ if coalesce((p_data->>'published')::boolean,true) then perform inlist_v2_private.workflow_roster_notice(p_org,mid,array[d],'Roster updated'); end if;$new$);
 if olddef=def then raise exception 'Expected notification source missing: inlist_v2_action 230';end if;
 olddef=def;
 def=replace(def,$old$ if k in ('swap','leave') and detail->>'partner_id' is not null then perform inlist_v2_private.notify(p_org,(detail->>'partner_id')::uuid,case when k='swap' then 'Shift swap request' else 'Handover request' end,'A colleague requested your acceptance'); end if;$old$,$new$ if k in ('swap','leave') and detail->>'partner_id' is not null then perform inlist_v2_private.workflow_request_notice(p_org,(detail->>'partner_id')::uuid,v_id,'partner');end if;$new$);
 if olddef=def then raise exception 'Expected notification source missing: inlist_v2_action 275';end if;
 olddef=def;
 def=replace(def,$old$ if mid is not null then perform inlist_v2_private.notify(p_org,mid, (case k when 'correction' then 'Miss Punch' when 'overtime' then 'OT' when 'swap' then 'Shift Change' when 'co' then 'CO' when 'leave' then 'Leave' else initcap(k) end)||' request pending', concat_ws(' | ', 'Employee: '||a.name, 'Code: '||a.employee_code, 'Department: '||a.department, 'Date: '||d::text||case when d2 is not null and d2<>d then ' to '||d2::text else '' end, 'Reason: '||left(trim(p_data->>'reason'),1500), 'Status: Pending') ); else for x in select id from public.inlist_v2_members where org_id=p_org and role='owner' and enabled loop perform inlist_v2_private.notify(p_org,x.id, (case k when 'correction' then 'Miss Punch' when 'overtime' then 'OT' when 'swap' then 'Shift Change' when 'co' then 'CO' when 'leave' then 'Leave' else initcap(k) end)||' request pending', concat_ws(' | ', 'Employee: '||a.name, 'Code: '||a.employee_code, 'Department: '||a.department, 'Date: '||d::text||case when d2 is not null and d2<>d then ' to '||d2::text else '' end, 'Reason: '||left(trim(p_data->>'reason'),1500), 'Status: Pending') ); end loop; end if;$old$,$new$ perform inlist_v2_private.workflow_request_notice(p_org,a.id,v_id,'submitted');
 if mid is not null then perform inlist_v2_private.workflow_request_notice(p_org,mid,v_id,'pending');else for x in select id from public.inlist_v2_members where org_id=p_org and role='owner' and enabled and id<>a.id loop perform inlist_v2_private.workflow_request_notice(p_org,x.id,v_id,'pending');end loop;end if;$new$);
 if olddef=def then raise exception 'Expected notification source missing: inlist_v2_action 276';end if;
 olddef=def;
 def=replace(def,$old$ perform inlist_v2_private.notify(p_org,swap_b.member_id,'Shift swap approved','Your published roster has changed');$old$,$new$ perform inlist_v2_private.workflow_roster_notice(p_org,swap_b.member_id,array[r.start_date],'Shift swap approved');$new$);
 if olddef=def then raise exception 'Expected notification source missing: inlist_v2_action 300';end if;
 olddef=def;
 def=replace(def,$old$ perform inlist_v2_private.notify(p_org,r.member_id,'Request '||replace(st,'_',' '),'Your '||r.kind||' request is '||replace(st,'_',' '));$old$,$new$ perform inlist_v2_private.workflow_request_notice(p_org,r.member_id,r.id,'decision');$new$);
 if olddef=def then raise exception 'Expected notification source missing: inlist_v2_action 308';end if;
 olddef=def;
 def=replace(def,$old$ if st='manager_approved' then for x in select id from public.inlist_v2_members where org_id=p_org and role='owner' and enabled loop perform inlist_v2_private.notify(p_org,x.id,'Final approval pending','A manager reviewed a staff request'); end loop; end if;$old$,$new$ if st='manager_approved' then for x in select id from public.inlist_v2_members where org_id=p_org and role='owner' and enabled and id<>r.member_id loop perform inlist_v2_private.workflow_request_notice(p_org,x.id,r.id,'final');end loop;end if;$new$);
 if olddef=def then raise exception 'Expected notification source missing: inlist_v2_action 309';end if;
 execute def;
 def=pg_get_functiondef('public.inlist_v2_control(uuid,text,jsonb)'::regprocedure);
 olddef=def;
 def=replace(def,$old$   perform inlist_v2_private.notify(p_org,m.id,'Roster updated','Your roster for '||d||' was updated by a developer');$old$,$new$   perform inlist_v2_private.workflow_roster_notice(p_org,m.id,array[d],'Roster updated by developer');$new$);
 if olddef=def then raise exception 'Expected notification source missing: inlist_v2_control 78';end if;
 olddef=def;
 def=replace(def,$old$   perform inlist_v2_private.notify(p_org,r.member_id,'Request status changed','Developer reviewed your '||r.kind||' request: '||st);$old$,$new$   perform inlist_v2_private.workflow_request_notice(p_org,r.member_id,r.id,'decision');$new$);
 if olddef=def then raise exception 'Expected notification source missing: inlist_v2_control 86';end if;
 execute def;
 def=pg_get_functiondef('public.inlist_v2_roster_import(uuid,text,jsonb)'::regprocedure);
 olddef=def;
 def=replace(def,$old$  foreach mid in array affected loop perform inlist_v2_private.notify(p_org,mid,'Roster updated','Your published roster was updated by a bulk roster upload. Open Shift Roster for dates and duty places.');end loop;$old$,$new$  foreach mid in array affected loop perform inlist_v2_private.workflow_roster_notice(p_org,mid,array(select split_part(vv,':',2)::date from unnest(seen) as vv where split_part(vv,':',1)=mid::text),'Roster updated');end loop;$new$);
 if olddef=def then raise exception 'Expected notification source missing: inlist_v2_roster_import 49';end if;
 execute def;
 def=pg_get_functiondef('inlist_v2_private.notify_owner_request()'::regprocedure);
 olddef=def;
 def=replace(def,$old$   perform inlist_v2_private.notify(new.org_id,x.id,'New staff request','A '||new.kind||' request was submitted for '||new.start_date||' to '||new.end_date||'. Open IN-LIST to review.');$old$,$new$   perform inlist_v2_private.workflow_request_notice(new.org_id,x.id,new.id,'pending');$new$);
 if olddef=def then raise exception 'Expected notification source missing: notify_owner_request 6';end if;
 execute def;
end $patch$;


-- Shared Brevo Free budget: reserve at least 100 of its 300 daily sends for Auth.
-- Count every claimed attempt over a rolling 24 hours, including uncertain/failed attempts.
-- This is intentionally conservative; external or Auth traffic can still consume the provider quota.
create table if not exists inlist_v2_private.workflow_mail_attempts (
 lease_id uuid primary key, job_id uuid not null, claimed_at timestamptz not null default now()
);
create index if not exists workflow_mail_attempts_claimed_idx on inlist_v2_private.workflow_mail_attempts(claimed_at);
alter table inlist_v2_private.workflow_mail_attempts enable row level security;
revoke all on inlist_v2_private.workflow_mail_attempts from public,anon,authenticated;
create or replace function public.inlist_v2_mail_allowed(p_id uuid,p_lease uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select from public.inlist_v2_email_outbox q
 join public.inlist_v2_notifications n on n.id=q.notification_id
 join public.inlist_v2_organizations o on o.id=n.org_id
 join public.inlist_v2_members m on m.org_id=n.org_id and m.id=n.member_id
 where q.id=p_id and q.lease_id=p_lease and q.status='sending'
   and o.developer_workflow_email_enabled and o.active and o.archived_at is null and o.suspended_at is null
   and m.enabled and not m.suspended and m.email=q.recipient
   and inlist_v2_private.workflow_mail_member_verified(n.org_id,n.member_id,q.recipient)
   and inlist_v2_private.workflow_mail_scope_allowed(n.id))
$$;
create or replace function public.inlist_v2_mail_claim(p_limit integer default 20)
returns setof public.inlist_v2_email_outbox language plpgsql security definer set search_path='' as $$
declare remaining int;
begin
 perform pg_advisory_xact_lock(hashtextextended('inlist-v2-workflow-mail-budget',0));
 update public.inlist_v2_email_outbox set status='failed',error='Interrupted delivery: verify mailbox before retry',lease_id=null where status='sending' and coalesce(last_attempt_at,created_at)<now()-interval '5 minutes';
 update public.inlist_v2_email_outbox q set status='failed',error='Not sent: developer workflow email disabled',lease_id=null
 from public.inlist_v2_notifications n join public.inlist_v2_organizations o on o.id=n.org_id
 where n.id=q.notification_id and not o.developer_workflow_email_enabled and q.status='pending';
 update public.inlist_v2_email_outbox q set status='failed',error='Recipient no longer active',lease_id=null
 where q.status='pending' and not exists(select from public.inlist_v2_notifications n join public.inlist_v2_members m on m.org_id=n.org_id and m.id=n.member_id join public.inlist_v2_organizations o on o.id=n.org_id where n.id=q.notification_id and m.enabled and not m.suspended and m.email=q.recipient and o.active and o.archived_at is null and o.suspended_at is null);
 update public.inlist_v2_email_outbox q set status='failed',error='Not sent: recipient email is not verified',lease_id=null
 where q.status='pending' and not exists(select from public.inlist_v2_notifications n where n.id=q.notification_id and inlist_v2_private.workflow_mail_member_verified(n.org_id,n.member_id,q.recipient));
 update public.inlist_v2_email_outbox q set status='failed',error='Not sent: workflow access no longer authorized',lease_id=null
 where q.status='pending' and not inlist_v2_private.workflow_mail_scope_allowed(q.notification_id);
 select greatest(0,200-count(*)::int) into remaining from inlist_v2_private.workflow_mail_attempts where claimed_at>=now()-interval '24 hours';
 if remaining=0 then return;end if;
 return query with selected as (
   select q.id from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id
   join public.inlist_v2_organizations o on o.id=n.org_id
   where q.status='pending' and q.attempts<5 and q.next_attempt_at<=now() and o.developer_workflow_email_enabled and o.active
     and o.archived_at is null and o.suspended_at is null
     and inlist_v2_private.workflow_mail_member_verified(n.org_id,n.member_id,q.recipient)
     and inlist_v2_private.workflow_mail_scope_allowed(n.id)
   order by q.created_at for update of q skip locked limit least(greatest(p_limit,1),10,remaining)
 ), leased as (
 update public.inlist_v2_email_outbox o set status='sending',attempts=attempts+1,last_attempt_at=now(),lease_id=gen_random_uuid() from selected where o.id=selected.id returning o.*
 ), charged as (
 insert into inlist_v2_private.workflow_mail_attempts(lease_id,job_id) select l.lease_id,l.id from leased l returning lease_id
 )
 select l.* from leased l join charged c on c.lease_id=l.lease_id;
end $$;
revoke all on function public.inlist_v2_mail_claim(integer),public.inlist_v2_mail_allowed(uuid,uuid) from public,anon,authenticated;
grant execute on function public.inlist_v2_mail_claim(integer),public.inlist_v2_mail_allowed(uuid,uuid) to service_role;
