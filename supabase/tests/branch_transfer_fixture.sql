insert into auth.users(id,email,email_confirmed_at) values
('52000000-0000-4000-8000-000000000001','qa-transfer-master@example.invalid',now()),
('52000000-0000-4000-8000-000000000002','qa-transfer-owner@example.invalid',now()),
('52000000-0000-4000-8000-000000000003','qa-transfer-staff@example.invalid',now()),
('52000000-0000-4000-8000-000000000004','qa-transfer-regional@example.invalid',now());
insert into public.inlist_v2_developers(email,enabled) values('qa-transfer-master@example.invalid',true);
select set_config('request.jwt.claims','{"sub":"52000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
insert into public.inlist_v2_organizations(id,code,name,org_type) values
('52000000-0000-4000-8000-000000000021','IN-TRANSFERQA1','QA Trash A','Hospital'),
('52000000-0000-4000-8000-000000000022','IN-TRANSFERQA2','QA Trash B','Hospital');
insert into public.inlist_v2_branches(id,org_id,code,name) values
('52000000-0000-4000-8000-000000000031','52000000-0000-4000-8000-000000000021','MAIN','Main'),
('52000000-0000-4000-8000-000000000032','52000000-0000-4000-8000-000000000022','MAIN','Main');
insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,branch_id) values
('52000000-0000-4000-8000-000000000041','52000000-0000-4000-8000-000000000021','qa-transfer-owner@example.invalid','OWNER','QA Owner','owner','52000000-0000-4000-8000-000000000002','52000000-0000-4000-8000-000000000031'),
('52000000-0000-4000-8000-000000000042','52000000-0000-4000-8000-000000000021','qa-transfer-staff@example.invalid','QA01','QA Staff','employee','52000000-0000-4000-8000-000000000003','52000000-0000-4000-8000-000000000031'),
('52000000-0000-4000-8000-000000000043','52000000-0000-4000-8000-000000000022','qa-transfer-staff@example.invalid','QA01','QA Other Staff','employee','52000000-0000-4000-8000-000000000003','52000000-0000-4000-8000-000000000032');
insert into inlist_v2_private.regional_developers(email,name,created_by,enabled,permissions,company_ids) values('qa-transfer-regional@example.invalid','QA Region','52000000-0000-4000-8000-000000000001',true,array['staff'],array['52000000-0000-4000-8000-000000000021'::uuid]);
insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source) values ('52000000-0000-4000-8000-000000000021','52000000-0000-4000-8000-000000000042','52000000-0000-4000-8000-000000000031',now()-interval '1 day','in','manual');
