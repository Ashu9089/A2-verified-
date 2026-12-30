-- V66: an employee-code correction is an explicit reviewed identity operation.
-- A new code must not silently inherit another machine code's punches.
create index if not exists inlist_biometric_inbox_member_source_idx on inlist_v2_private.biometric_inbox(mapped_member,link_id,employee_code) where mapped_member is not null;
create table inlist_v2_private.employee_code_change_permits(
 tx bigint not null, member_id uuid not null, old_code text not null, new_code text not null,
 primary key(tx,member_id)
);
alter table inlist_v2_private.employee_code_change_permits enable row level security;
revoke all on inlist_v2_private.employee_code_change_permits from public,anon,authenticated;

create function inlist_v2_private.guard_employee_code_change()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if upper(trim(new.employee_code)) is not distinct from upper(trim(old.employee_code)) then return new;end if;
 delete from inlist_v2_private.employee_code_change_permits
 where tx=txid_current() and member_id=old.id and old_code=old.employee_code and new_code=new.employee_code;
 if not found then raise exception 'Use Correct Employee ID to review biometric records before changing an existing ID';end if;
 return new;
end $$;
revoke all on function inlist_v2_private.guard_employee_code_change() from public,anon,authenticated;
create trigger inlist_v2_guard_employee_code_change before update of employee_code on public.inlist_v2_members
for each row execute function inlist_v2_private.guard_employee_code_change();

create function public.inlist_v2_employee_code_correction(p_org uuid,p_action text,p_data jsonb default '{}')
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype; m public.inlist_v2_members%rowtype; e text;
 mid uuid; code text; master boolean; regional boolean; dev boolean;
 raw_count int; exact_count int; other_bio int; new_pending int; wrong_codes jsonb; projections jsonb; source_keys jsonb;
 blocker text; version text; n int; reason text; latest_date date; first_date date;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified email required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 if p_action not in ('preview','apply') or p_action is null then raise exception 'Unknown employee ID action';end if;
 master=coalesce(inlist_v2_private.is_verified_developer(),false);
 regional=coalesce(inlist_v2_private.regional_can(p_org,'staff'),false) and coalesce(inlist_v2_private.regional_can(p_org,'attendance'),false);
 dev=coalesce((p_data->>'developer')::boolean,false);
 if dev then
  if not (master or regional) then raise exception 'Developer staff and attendance permission required';end if;
 else
  select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and role='owner' and enabled and not suspended and staff_trashed_at is null;
  if not found or not inlist_v2_private.member_feature_allowed(a,'employees') then raise exception 'Company Owner required';end if;
 end if;
 if not exists(select from public.inlist_v2_organizations o where o.id=p_org and o.active and o.archived_at is null and o.suspended_at is null) then raise exception 'Company unavailable';end if;
 mid=(p_data->>'member_id')::uuid;code=upper(trim(coalesce(p_data->>'new_code','')));
 if length(code) not between 1 and 60 or code ~ '[[:cntrl:]]' then raise exception 'Enter valid Employee ID';end if;
 if p_action='apply' then
  -- Serialize against the receiver, which locks each source link while mapping.
  perform 1 from public.inlist_v2_organizations where id=p_org for update;
  perform 1 from inlist_v2_private.biometric_links l where l.org_id=p_org order by l.id for update;
  perform pg_advisory_xact_lock(hashtextextended(mid::text||':requests',0));
  perform 1 from public.inlist_v2_requests r where r.org_id=p_org and r.member_id=mid for update;
  perform inlist_v2_private.leave_lock(mid);
  perform pg_advisory_xact_lock(hashtextextended('payroll:'||p_org::text||':'||mid::text,0));
  select * into m from public.inlist_v2_members where id=mid and org_id=p_org and role<>'owner' and staff_trashed_at is null for update;
 else select * into m from public.inlist_v2_members where id=mid and org_id=p_org and role<>'owner' and staff_trashed_at is null;end if;
 if not found then raise exception 'Staff unavailable';end if;
 if not dev and not inlist_v2_private.can_manage(a,m,'employees') then raise exception 'Staff access denied';end if;
 if not (dev and master) and 'employee_code'=any(coalesce(m.developer_locked_fields,'{}')) then raise exception 'Employee ID locked by Master Developer';end if;
 if code=upper(trim(m.employee_code)) then raise exception 'Enter a different correct Employee ID';end if;
 if exists(select from public.inlist_v2_members x where x.org_id=p_org and x.id<>mid and upper(trim(x.employee_code))=code) then raise exception 'Employee ID already belongs to another account';end if;
 -- Any source code which differs from the confirmed correct ID must be reviewed.
 -- Exact traceability protects manual corrections, source deduplication and other branches.
 select count(*),min((b.punched_at at time zone 'Asia/Kolkata')::date),max((b.punched_at at time zone 'Asia/Kolkata')::date),
 coalesce(jsonb_agg(jsonb_build_object('link_id',b.link_id,'row_id',b.row_id,'prior_mapped_at',b.mapped_at) order by b.link_id,b.row_id),'[]')
 into raw_count,first_date,latest_date,source_keys
 from inlist_v2_private.biometric_inbox b join inlist_v2_private.biometric_links l on l.id=b.link_id
 where l.org_id=p_org and b.mapped_member=mid and b.employee_code<>code;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.employee_code),'[]') into wrong_codes from
 (select b.employee_code,count(*) scans from inlist_v2_private.biometric_inbox b join inlist_v2_private.biometric_links l on l.id=b.link_id where l.org_id=p_org and b.mapped_member=mid and b.employee_code<>code group by b.employee_code)x;
 select count(*),coalesce(jsonb_agg(to_jsonb(p) order by b.link_id,b.row_id),'[]') into exact_count,projections
 from inlist_v2_private.biometric_inbox b join inlist_v2_private.biometric_links l on l.id=b.link_id join public.inlist_v2_punches p on p.org_id=l.org_id and p.external_id='bridge:'||b.link_id||':'||b.row_id
 where l.org_id=p_org and l.branch_id=m.branch_id and b.mapped_member=mid and b.employee_code<>code
 and p.member_id=mid and p.branch_id=l.branch_id and p.source='biometric' and p.punch_at=b.punched_at and p.direction=b.direction
 and not exists(select from inlist_v2_private.developer_punch_corrections c where c.punch_id=p.id);
 select count(*) into other_bio from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=mid and p.source='biometric'
 and not exists(select from inlist_v2_private.biometric_inbox b join inlist_v2_private.biometric_links l on l.id=b.link_id where l.org_id=p_org and b.mapped_member=mid and p.external_id='bridge:'||b.link_id||':'||b.row_id);
 select count(*) into new_pending from inlist_v2_private.biometric_inbox b join inlist_v2_private.biometric_links l on l.id=b.link_id
 where l.org_id=p_org and l.branch_id=m.branch_id and l.enabled and b.employee_code=code and b.mapped_at is null and b.mapped_member is null and b.direction in ('in','out');
 if exists(select from inlist_v2_private.biometric_inbox b join inlist_v2_private.biometric_links l on l.id=b.link_id where l.org_id=p_org and l.branch_id=m.branch_id and b.employee_code=code and b.mapped_member is not null and b.mapped_member<>mid) then blocker='Correct ID already has punches linked to another account; Developer must reconcile first';
 elsif raw_count<>exact_count or other_bio>0 then blocker='Some previous biometric records were edited, grouped, or lack exact source links. Developer must reconcile them first';
 elsif raw_count>0 and (exists(select from public.inlist_v2_records r where r.org_id=p_org and r.member_id=mid and r.kind='payslip')
   or exists(select from inlist_v2_private.leave_lots l where l.org_id=p_org and l.member_id=mid and l.leave_type='CO Leave')
   or exists(select from public.inlist_v2_requests r where r.org_id=p_org and r.member_id=mid and r.status in ('approved','manager_approved') and r.kind in ('correction','overtime','leave') and r.start_date<=latest_date+1 and r.end_date>=first_date-1)) then blocker='Existing payroll, CO credit or approved request requires reconciliation before changing this ID';
 end if;
 -- Bound to the exact preview, not merely a count.
 version=md5(jsonb_build_object('org',p_org,'member',mid,'old',m.employee_code,'new',code,'branch',m.branch_id,'sources',source_keys,'projections',projections,'pending',new_pending,'blocker',blocker)::text);
 if p_action='preview' then return jsonb_build_object('member_id',mid,'old_code',m.employee_code,'new_code',code,'wrong_codes',wrong_codes,'wrong_scans',raw_count,'correct_pending',new_pending,'first_date',first_date,'last_date',latest_date,'blocker',blocker,'version',version);end if;
 if blocker is not null then raise exception '%',blocker;end if;
 if p_data->>'version' is distinct from version then raise exception 'Biometric records changed after preview; review the correction again';end if;
 reason=trim(coalesce(p_data->>'reason',''));
 if length(reason)<3 or length(reason)>1000 or p_data->>'confirmed' is distinct from 'true' or upper(trim(coalesce(p_data->>'confirm_code',''))) is distinct from code then raise exception 'Confirm the correct ID and enter an audit reason';end if;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'employee_code:correct_biometric_mapping',mid,
 jsonb_build_object('old_code',m.employee_code,'new_code',code,'reason',reason,'source_codes',wrong_codes,'source_keys',source_keys,'original_projections',projections,'unlinked',raw_count,'correct_pending',new_pending));
 delete from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=mid and p.id in (select (v->>'id')::uuid from jsonb_array_elements(projections) v);
 get diagnostics n=row_count;if n<>exact_count then raise exception 'Punch count changed; retry preview';end if;
 update inlist_v2_private.biometric_inbox b set mapped_member=null,mapped_at=null where b.mapped_member=mid and exists(select from jsonb_array_elements(source_keys)v where b.link_id=(v->>'link_id')::uuid and b.row_id=(v->>'row_id')::bigint);
 get diagnostics n=row_count;if n<>raw_count then raise exception 'Source count changed; retry preview';end if;
 insert into inlist_v2_private.employee_code_change_permits values(txid_current(),mid,m.employee_code,code);
 update public.inlist_v2_members set employee_code=code where id=mid and org_id=p_org;
 return jsonb_build_object('ok',true,'employee_code',code,'unlinked',raw_count,'correct_pending',new_pending);
end $$;
revoke all on function public.inlist_v2_employee_code_correction(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_employee_code_correction(uuid,text,jsonb) to authenticated;
