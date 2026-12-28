insert into auth.users(id,email,email_confirmed_at) values
('51000000-0000-4000-8000-000000000001','qa-billing-master@example.invalid',now()),
('51000000-0000-4000-8000-000000000002','qa-billing-owner@example.invalid',now()),
('51000000-0000-4000-8000-000000000003','qa-billing-staff@example.invalid',now()),
('51000000-0000-4000-8000-000000000004','qa-billing-regional@example.invalid',now());
insert into public.inlist_v2_developers(email,enabled) values('qa-billing-master@example.invalid',true);
select set_config('request.jwt.claims','{"sub":"51000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
insert into public.inlist_v2_organizations(id,code,name,org_type) values
('51000000-0000-4000-8000-000000000021','IN-BILLQA1','QA Trash A','Hospital'),
('51000000-0000-4000-8000-000000000022','IN-BILLQA2','QA Trash B','Hospital');
insert into public.inlist_v2_branches(id,org_id,code,name) values
('51000000-0000-4000-8000-000000000031','51000000-0000-4000-8000-000000000021','MAIN','Main'),
('51000000-0000-4000-8000-000000000032','51000000-0000-4000-8000-000000000022','MAIN','Main');
insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,branch_id) values
('51000000-0000-4000-8000-000000000041','51000000-0000-4000-8000-000000000021','qa-billing-owner@example.invalid','OWNER','QA Owner','owner','51000000-0000-4000-8000-000000000002','51000000-0000-4000-8000-000000000031'),
('51000000-0000-4000-8000-000000000042','51000000-0000-4000-8000-000000000021','qa-billing-staff@example.invalid','QA01','QA Staff','employee','51000000-0000-4000-8000-000000000003','51000000-0000-4000-8000-000000000031'),
('51000000-0000-4000-8000-000000000043','51000000-0000-4000-8000-000000000022','qa-billing-staff@example.invalid','QA01','QA Other Staff','employee','51000000-0000-4000-8000-000000000003','51000000-0000-4000-8000-000000000032');
insert into inlist_v2_private.regional_developers(email,name,created_by,enabled,permissions,company_ids) values('qa-billing-regional@example.invalid','QA Region','51000000-0000-4000-8000-000000000001',true,array['staff'],array['51000000-0000-4000-8000-000000000021'::uuid]);
insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source) values ('51000000-0000-4000-8000-000000000021','51000000-0000-4000-8000-000000000042','51000000-0000-4000-8000-000000000031',now()-interval '1 day','in','manual');
update public.inlist_v2_organizations set plan='paid',report_export_mode='feature',features=array['attendance','reports']::text[] where id='51000000-0000-4000-8000-000000000021';
update public.inlist_v2_organizations set report_export_mode='blocked' where id='51000000-0000-4000-8000-000000000022';
set local role authenticated;
do $$ declare o uuid='51000000-0000-4000-8000-000000000021'; other uuid='51000000-0000-4000-8000-000000000022'; r jsonb; j jsonb; invoice uuid; day_ist date=(now() at time zone 'Asia/Kolkata')::date;begin
perform set_config('request.jwt.claims','{"sub":"51000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
begin perform public.inlist_v2_billing(o,'get','{}');raise exception 'Owner allowed';exception when others then if sqlerrm<>'Master Developer required' then raise;end if;end;
perform set_config('request.jwt.claims','{"sub":"51000000-0000-4000-8000-000000000004","role":"authenticated"}',true);
begin perform public.inlist_v2_billing(o,'get','{}');raise exception 'Regional allowed';exception when others then if sqlerrm<>'Master Developer required' then raise;end if;end;
perform set_config('request.jwt.claims','{"sub":"51000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
r=public.inlist_v2_billing(o,'get','{}');if r->>'billing_mode'<>'free' or r->>'legacy_plan'<>'paid' or (r->>'staff_count')::int<>1 then raise exception 'Default/count wrong %',r;end if;
j=jsonb_build_object('billing_mode','paid','rate_per_staff',40,'gate_reports',true,'expires_on',day_ist-1,'reason','QA only','confirmed',true);
perform public.inlist_v2_billing(o,'settings',j);
r=public.inlist_v2_billing(o,'get','{}');if r->>'billing_mode'<>'paid' or r->>'report_export_mode'<>'plan' then raise exception 'Gate failed %',r;end if;
perform public.inlist_v2_billing(other,'settings',j);
r=public.inlist_v2_billing(other,'get','{}');if r->>'report_export_mode'<>'blocked' then raise exception 'Blocked overridden';end if;
j=jsonb_build_object('billing_month',date_trunc('month',day_ist::timestamp)::date,'due_on',day_ist,'expected_staff_count',1,'expected_rate',40,'reason','QA invoice','confirmed',true);
r=public.inlist_v2_billing(o,'invoice',j);invoice=(r->>'invoice_id')::uuid;
begin perform public.inlist_v2_billing(o,'invoice',j);raise exception 'Duplicate allowed';exception when others then if sqlerrm<>'Invoice already exists for this company and month' then raise;end if;end;
begin perform public.inlist_v2_billing(other,'payment',jsonb_build_object('invoice_id',invoice,'status','paid','paid_on',day_ist,'reason','QA cross','confirmed',true));raise exception 'Cross-company allowed';exception when others then if sqlerrm<>'Invoice unavailable' then raise;end if;end;
perform public.inlist_v2_billing(o,'payment',jsonb_build_object('invoice_id',invoice,'status','paid','paid_on',day_ist,'reason','QA paid','confirmed',true));
r=public.inlist_v2_billing(o,'get','{}');if (r->'invoices'->0->>'amount')::numeric<>40 or r->'invoices'->0->>'status'<>'paid' or (r->>'expires_on')::date<>day_ist-1 then raise exception 'Invoice/payment snapshot wrong %',r;end if;
perform set_config('request.jwt.claims','{"sub":"51000000-0000-4000-8000-000000000003","role":"authenticated"}',true);
r=public.inlist_v2_snapshot(o);if r is null then raise exception 'Expired login blocked';end if;
perform set_config('request.jwt.claims','{"sub":"51000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
perform public.inlist_v2_billing(o,'renew',jsonb_build_object('expires_on',day_ist+30,'confirmed',true,'reason','QA renew'));
perform public.inlist_v2_billing(o,'settings','{"billing_mode":"free","confirmed":true,"reason":"QA revert"}');
r=public.inlist_v2_billing(o,'get','{}');if r->>'billing_mode'<>'free' or r->>'report_export_mode'<>'feature' then raise exception 'Free revert wrong %',r;end if;
end $$;
reset role;
do $$begin if not exists(select from public.inlist_v2_punches where member_id='51000000-0000-4000-8000-000000000042') then raise exception 'Punch history changed';end if;if has_function_privilege('anon','public.inlist_v2_billing(uuid,text,jsonb)','execute') then raise exception 'Anon grant';end if;end $$;
select 'V51 billing QA passed' result;
rollback;
