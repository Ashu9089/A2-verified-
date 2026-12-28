const {PGlite}=await import(process.env.PGLITE_MODULE);
import fs from 'node:fs';
const db=new PGlite();await db.exec(fs.readFileSync(new URL('./business_centers_fixture_schema.sql',import.meta.url),'utf8'));
await db.exec(`
create function inlist_v2_private.assert_workspace_available(p_org uuid) returns void language sql as $$select$$;
create table public.inlist_v2_rosters(id uuid primary key default gen_random_uuid(),org_id uuid,member_id uuid,work_date date,end_at timestamptz);
create table public.inlist_v2_requests(id uuid primary key default gen_random_uuid(),org_id uuid,member_id uuid,manager_id uuid,status text,end_date date,details jsonb);
create table inlist_v2_private.biometric_links(id uuid primary key,org_id uuid,branch_id uuid,enabled boolean);
create table inlist_v2_private.biometric_inbox(link_id uuid,employee_code text,mapped_member uuid);
`);
const perms=fs.readFileSync(new URL('../migrations/20261226012600_individual_permissions.sql',import.meta.url),'utf8');await db.exec(perms.slice(perms.indexOf('create or replace function inlist_v2_private.member_feature_allowed'),perms.indexOf('create or replace function inlist_v2_private.guard_developer_permission_changes')));
for(const file of ['20261229002300_hr_extension_permissions.sql','20261229002302_branch_transfer.sql'])await db.exec(fs.readFileSync(new URL('../migrations/'+file,import.meta.url),'utf8'));
let f=fs.readFileSync(new URL('./branch_transfer_fixture.sql',import.meta.url),'utf8');
await db.exec(f);
await db.exec("insert into inlist_v2_private.hr_extension_permissions(org_id,branch_transfer) values('52000000-0000-4000-8000-000000000021',true)");
await db.exec(`
insert into public.inlist_v2_branches(id,org_id,code,name) values('52000000-0000-4000-8000-000000000033','52000000-0000-4000-8000-000000000021','BR2','Second');
update public.inlist_v2_punches set direction='out',punch_at=now()-interval '2 day' where member_id='52000000-0000-4000-8000-000000000042';
do $$ declare o uuid='52000000-0000-4000-8000-000000000021'; m uuid='52000000-0000-4000-8000-000000000042'; b uuid='52000000-0000-4000-8000-000000000033'; r jsonb;j jsonb;version text;begin
 perform set_config('request.jwt.claims','{"sub":"52000000-0000-4000-8000-000000000004","role":"authenticated"}',true);
 begin perform public.inlist_v2_branch_transfer(o,'get',jsonb_build_object('member_id',m));raise exception 'Regional allowed';exception when others then if sqlerrm<>'Company Owner or Master Developer required' then raise;end if;end;
 perform set_config('request.jwt.claims','{"sub":"52000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
 j=jsonb_build_object('member_id',m,'branch_id',b,'manager_id','');r=public.inlist_v2_branch_transfer(o,'preview',j);
 if jsonb_array_length(r->'blockers')<>0 then raise exception 'Unexpected blocks %',r;end if;version=r->>'version';
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,end_at) values(o,m,(now() at time zone 'Asia/Kolkata')::date+1,now()+interval '1 day');
 r=public.inlist_v2_branch_transfer(o,'preview',j);if jsonb_array_length(r->'blockers')=0 then raise exception 'Roster block missing';end if;
 delete from public.inlist_v2_rosters where member_id=m;
 begin perform public.inlist_v2_branch_transfer(o,'commit',j||jsonb_build_object('version','stale','employee_code','QA01','confirmed',true,'reason','QA moving'));raise exception 'Stale allowed';exception when others then if sqlerrm<>'Transfer preview changed; preview again' then raise;end if;end;
 perform public.inlist_v2_branch_transfer(o,'commit',j||jsonb_build_object('version',version,'employee_code','QA01','confirmed',true,'reason','QA moving'));
 if not exists(select from public.inlist_v2_members where id=m and branch_id=b and employee_code='QA01') then raise exception 'Membership wrong';end if;
 if not exists(select from public.inlist_v2_punches where member_id=m and branch_id='52000000-0000-4000-8000-000000000031') then raise exception 'History wrong';end if;
 if not exists(select from inlist_v2_private.branch_transfers where org_id=o and member_id=m and to_branch=b) then raise exception 'No audit';end if;
 end $$;
`);
console.log('PASS: PGlite scope, blocker, stale version, immediate transfer, raw punch branch/history and audit preservation');await db.close();
