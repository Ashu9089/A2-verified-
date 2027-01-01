-- V101: Owner inbox receipt for actual published roster changes. One receipt per affected staff member per save, not per duty date.
create or replace function inlist_v2_private.workflow_roster_notice(p_org uuid,p_member uuid,p_dates date[],p_title text)
returns void language plpgsql set search_path='' as $$
declare body text;first_date date;last_date date;n int;
 owner_body text; changed_dates date[]; editor jsonb; subject public.inlist_v2_members%rowtype;
begin
 select min(d),max(d),count(distinct d)::int into first_date,last_date,n from unnest(p_dates)d;
 body=concat('Updated by: ',inlist_v2_private.workflow_actor_label(p_org),E'\n','Updated at: ',inlist_v2_private.workflow_time(now()),E'\n',
 case when n>1 then concat('Roster update: ',to_char(first_date,'DD-MM-YYYY'),' to ',to_char(last_date,'DD-MM-YYYY'),' (',n,' updated duty dates)',E'\n') else '' end,
 E'\n','Published roster:',E'\n',inlist_v2_private.workflow_roster_text(p_org,p_member,p_dates));
 perform inlist_v2_private.notify_workflow(p_org,p_member,p_member,null,'self',p_title,body);
 -- Only add the Owner inbox receipt for actual published changes captured by V100
 -- in this transaction. Existing employee delivery and Developer email gates stay intact.
 -- No draft-only, unrelated historical, no-op or self-owner notification.
 if auth.uid() is null or inlist_v2_private.verified_email() is null then return;end if;
 select array_agg(distinct (a.details->>'work_date')::date order by (a.details->>'work_date')::date),
        (array_agg(a.details->'editor' order by a.id desc))[1]
 into changed_dates,editor
 from public.inlist_v2_audit a
 where a.org_id=p_org and a.action='roster:change' and a.actor=auth.uid()
   and a.created_at=transaction_timestamp()
   and a.details->>'member_id'=p_member::text
   and a.details->>'work_date' in (select d::text from unnest(p_dates) d)
   and a.details->'after'->>'published'='true'
   and a.details->'editor'->>'role' is not null
   and a.details->'editor'->>'role'<>'owner';
 if coalesce(cardinality(changed_dates),0)=0 then return;end if;
 select * into subject from public.inlist_v2_members m
 where m.id=p_member and m.org_id=p_org and m.enabled and not m.suspended and m.staff_trashed_at is null;
 if not found then return;end if;
 n=cardinality(changed_dates); first_date=changed_dates[1];last_date=changed_dates[n];
 owner_body=concat('Employee: ',subject.name,' (',subject.employee_code,')',E'\n',
   'Updated by: ',editor->>'name',' (',case editor->>'role' when 'hr' then 'HR' else initcap(editor->>'role') end,
   case when nullif(editor->>'employee_code','') is not null then ' · '||(editor->>'employee_code') else '' end,')',E'\n',
   'Updated at: ',inlist_v2_private.workflow_time(now()),E'\n',
   'Duty date: ',to_char(first_date,'DD-MM-YYYY'),
   case when n>1 then concat(' to ',to_char(last_date,'DD-MM-YYYY'),' (',n,' updated duty dates)') else '' end,E'\n\n',
   inlist_v2_private.workflow_roster_text(p_org,p_member,changed_dates));
 -- Owner copy is in-app only. No new external email or quota usage.
 insert into public.inlist_v2_notifications(org_id,member_id,title,body)
 select p_org,m.id,'Staff roster updated',owner_body
 from public.inlist_v2_members m
 join public.inlist_v2_organizations o on o.id=m.org_id
 where m.org_id=p_org and m.role='owner' and m.enabled and not m.suspended
   and m.staff_trashed_at is null and m.id<>p_member and m.auth_id is distinct from auth.uid()
   and o.active and o.suspended_at is null and o.archived_at is null and 'notifications'=any(o.features)
   and 'roster'=any(o.features)
   and inlist_v2_private.member_feature_allowed(m,'notifications')
   and inlist_v2_private.member_feature_allowed(m,'roster');

end $$;
revoke all on function inlist_v2_private.workflow_roster_notice(uuid,uuid,date[],text) from public,anon,authenticated;
