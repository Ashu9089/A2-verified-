-- Synthetic fixture only; execute within transaction rollback.
do $qa$
declare a uuid;dev uuid;e text;o uuid:=gen_random_uuid();o2 uuid:=gen_random_uuid();m1 uuid:=gen_random_uuid();m2 uuid:=gen_random_uuid();m3 uuid:=gen_random_uuid();m4 uuid:=gen_random_uuid();foreign_id uuid:=gen_random_uuid();b uuid:=gen_random_uuid();r jsonb;n jsonb;deny boolean;
begin
 select u.id,u.email into a,e from auth.users u where u.email_confirmed_at is not null and u.email is not null and not exists(select from public.inlist_v2_developers d where lower(d.email)=lower(u.email)) limit 1;
 select u.id into dev from auth.users u join public.inlist_v2_developers dd on lower(dd.email)=lower(u.email) where dd.enabled and u.email_confirmed_at is not null limit 1;
 if a is null or dev is null then raise exception 'Test principals unavailable';end if;
 perform set_config('request.jwt.claim.sub',dev::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',dev,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,active,max_staff,features) values(o,'QA-'||left(o::text,8),'Synthetic nursing departments','hospital',true,10,array['attendance','roster']), (o2,'QA-'||left(o2::text,8),'Other organization','hospital',true,10,array['attendance','roster']);
 insert into public.inlist_v2_branches(id,org_id,code,name) values(b,o,'MAIN','Synthetic Ward');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,department,branch_id,enabled,auth_id) values
 (gen_random_uuid(),o,e,'OWNER','QA owner','owner','Admin',b,true,a),
 (m1,o,'qa-dept-1@example.invalid','001','QA nurse 1','employee','Nursing',b,true,null),
 (m2,o,'qa-dept-2@example.invalid','002','QA nurse 2','employee',' nursing ',b,true,null),
 (m3,o,'qa-dept-3@example.invalid','003','QA lab','employee','Lab',b,true,null),
 (m4,o,'qa-dept-4@example.invalid','004','QA inactive','employee','Nursing',b,false,null),
 (foreign_id,o2,'qa-dept-foreign@example.invalid','005','QA external','employee','Nursing',null,true,null);
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off,shift_blocks) values
 (o,m1,'2026-12-27','2026-12-27 20:00+05:30','2026-12-28 08:00+05:30','Night',true,false,'[{"type":"night","name":"Night","place":"ICU","start_at":"2026-12-27T20:00:00+05:30","end_at":"2026-12-28T08:00:00+05:30"}]'),
 (o,m2,'2026-12-28','2026-12-28 08:00+05:30','2026-12-28 20:00+05:30','Double',true,false,'[{"type":"morning","name":"Morning","place":"GW","start_at":"2026-12-28T08:00:00+05:30","end_at":"2026-12-28T14:00:00+05:30"},{"type":"evening","name":"Evening","place":"PVT","start_at":"2026-12-28T14:00:00+05:30","end_at":"2026-12-28T20:00:00+05:30"}]'),
 (o,m3,'2026-12-28','2026-12-28 08:00+05:30','2026-12-28 14:00+05:30','Morning',false,false,'[]'),
 (o,m4,'2026-12-28','2026-12-28 00:00+05:30','2026-12-28 08:00+05:30','Night',true,false,'[]');
 r=inlist_v2_private.owner_department_breakdown(o,true,'2026-12-28 07:00+05:30');
 select x into n from jsonb_array_elements(r) x where lower(x->>'department')='nursing';
 if jsonb_array_length(r)<>2 or (n->>'active')::int<>2 or (n->>'inactive')::int<>1 or (n->>'scheduled_today')::int<>2 or (n->>'scheduled_now')::int<>1 or jsonb_array_length(n->'places')<>3 then raise exception 'Department / place count mismatch %',r;end if;
 if not exists(select from jsonb_array_elements(n->'places') x where x->>'place'='ICU' and (x->>'scheduled_now')::int=1) then raise exception 'Overnight roster lost';end if;
 r=inlist_v2_private.owner_department_breakdown(o,true,'2026-12-28 14:00+05:30');
 select x into n from jsonb_array_elements(r) x where lower(x->>'department')='nursing';
 if (n->>'scheduled_now')::int<>1 or not exists(select from jsonb_array_elements(n->'places') x where x->>'place'='PVT' and (x->>'scheduled_now')::int=1) then raise exception 'Half-open shift handoff mismatch';end if;
 r=inlist_v2_private.owner_department_breakdown(o,false,'2026-12-28 07:00+05:30');
 if exists(select from jsonb_array_elements(r) x where x->'places'<>'null'::jsonb) then raise exception 'Disabled roster leaked places';end if;
 perform set_config('request.jwt.claim.sub',a::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
 r=public.inlist_v2_dashboard(o,'summary','{}');
 if jsonb_array_length(r->'departments')<>2 then raise exception 'Dashboard summary not wired %',r;end if;
 deny=false;begin perform public.inlist_v2_dashboard(o2,'summary','{}');exception when others then deny=true;end;if not deny then raise exception 'Cross company summary allowed';end if;
end $qa$;
select 'PASS: department active/inactive totals, scoped roster places, overnight and double shift handoff, permissions' as result;
