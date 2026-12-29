// Run only on a disposable PGlite database with synthetic fixture data.
import fs from 'node:fs';
import assert from 'node:assert/strict';
const {PGlite}=await import(process.env.PGLITE_MODULE);
const db=new PGlite();
const read=p=>fs.readFileSync(new URL(p,import.meta.url),'utf8'),mig=p=>read('../migrations/'+p);
function fn(sql,n){const i=sql.indexOf('create or replace function inlist_v2_private.'+n+'(');if(i<0)throw Error(n);return sql.slice(i,sql.indexOf('$$;',sql.indexOf('$$',i)+2)+3);}
try{
 await db.exec(read('./business_centers_fixture_schema.sql'));
 const perm=mig('20261226012600_individual_permissions.sql');
 await db.exec(['member_feature_allowed','management_allowed','can_manage'].map(n=>fn(perm,n)).join('\n'));
 await db.exec(`create function inlist_v2_private.assert_workspace_available(p_org uuid) returns void language sql as $$select$$;
 alter table public.inlist_v2_punches add column external_id text;
 create table public.inlist_v2_rosters(id uuid primary key default gen_random_uuid(),org_id uuid,member_id uuid,work_date date,shift_name text,start_at timestamptz,end_at timestamptz,published boolean,is_weekly_off boolean,shift_blocks jsonb,unique(org_id,member_id,work_date));
 create table public.inlist_v2_requests(id uuid primary key default gen_random_uuid(),org_id uuid,member_id uuid,kind text,status text,details jsonb,start_date date,end_date date,updated_at timestamptz default now());
 create table inlist_v2_private.developer_punch_corrections(org_id uuid,member_id uuid,punch_id uuid,after_record jsonb);`);
 await db.exec(fn(mig('20261226141000_roster_overnight_attendance.sql'),'attendance_duty_date'));
 await db.exec(fn(mig('20261227093500_effective_biometric_punches.sql'),'effective_punches'));
 await db.exec(mig('20261227132000_group_audited_biometric_manual_duplicate.sql'));
 const manual=mig('20261227133000_payroll_verified_developer_manual_corrections.sql');
 await db.exec(manual.slice(0,manual.indexOf(' -- Keep summary counts'))+'end $m$;');
 const mixed=mig('20261227141000_roster_verified_mixed_punches.sql');
 await db.exec(mixed.slice(0,mixed.indexOf(' -- Explicit Developer edits'))+'end $m$;');
 await db.exec(mig('20261226181000_company_dashboard_drilldown.sql'));
 await db.exec(mig('20261228124000_owner_department_duty_breakdown.sql'));
 await db.exec(mig('20261229114100_owner_live_punch_department_cards.sql'));
 const org='10000000-0000-0000-0000-000000000001',other='10000000-0000-0000-0000-000000000002',branch='10000000-0000-0000-0000-000000000003',owner='20000000-0000-0000-0000-000000000001',staff='20000000-0000-0000-0000-000000000002';
 const mid=i=>'30000000-0000-0000-0000-'+String(i).padStart(12,'0');
 await db.exec(`insert into auth.users values ('${owner}','owner@example.invalid',now()),('${staff}','staff@example.invalid',now());
 insert into public.inlist_v2_organizations(id,code,name) values ('${org}','QA','Fixture'),('${other}','OTHER','Other');
 insert into public.inlist_v2_branches values ('${branch}','${org}','MAIN','Main');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,branch_id,department) values ('${mid(0)}','${org}','owner@example.invalid','OWNER','Owner','owner','${owner}','${branch}','Admin');`);
 const defs=[[1,'Nursing'],[2,' nursing '],[3,'Lab'],[4,'Pharmacy'],[5,'Nursing'],[6,'RMO'],[7,'Nursing'],[8,'Radiology'],[9,'Security'],[10,'Nursing'],[11,'Nursing'],[12,'Other']];
 for(const [i,dept] of defs)await db.query('insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,branch_id,department,enabled,staff_trashed_at) values($1,$2,$3,$4,$5,\'employee\',$6,$7,$8,$9,$10)',[mid(i),i===11?other:org,i===1?'staff@example.invalid':`staff${i}@example.invalid`,String(i).padStart(3,'0'),`Staff ${i}`,i===1?staff:null,i===11?null:branch,dept,i!==10,i===12?'2026-12-29T00:00:00Z':null]);
 const day='2026-12-29',y='2026-12-28';
 const ts=(date,time)=>date+'T'+time+':00+05:30';
 const shift=async(i,date,st,en,places,overnight=false)=>{const end=overnight?day:date;await db.query('insert into public.inlist_v2_rosters(org_id,member_id,work_date,shift_name,start_at,end_at,published,is_weekly_off,shift_blocks) values($1,$2,$3,$4,$5,$6,true,false,$7::jsonb)',[org,mid(i),date,overnight?'Night':'Duty',ts(date,st),ts(end,en),JSON.stringify(places.map(([place,a,b,last])=>({place,start_at:ts(date,a),end_at:ts(last?end:date,b)})))])};
 const punch=async(i,date,time,direction='in')=>db.query("insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source) values($1,$2,$3,$4,$5,'biometric')",[i===11?other:org,mid(i),i===11?null:branch,ts(date,time),direction]);
 await shift(1,day,'08:00','14:00',[['ICU','08:00','14:00']]);
 await shift(2,day,'08:00','14:00',[['GW','08:00','14:00']]); // roster only, no punch
 await shift(3,day,'05:00','10:00',[['Lab','05:00','10:00']]);await punch(3,day,'05:00');await punch(3,day,'10:00');
 await shift(5,y,'20:00','08:00',[['ICU','20:00','08:00',true]],true);await punch(5,y,'20:00');
 await shift(6,y,'20:00','08:00',[['EMR','20:00','08:00',true]],true);await punch(6,y,'20:00');await punch(6,day,'08:00','out');
 await shift(7,day,'08:00','20:00',[['GW','08:00','14:00'],['PVT','14:00','20:00']]);await punch(7,day,'08:00');
 await punch(8,y,'10:00'); // old missed OUT must not live forever
 await punch(9,day,'06:00');await punch(9,day,'11:00','out'); // explicit OUT
 await punch(1,day,'08:00');await punch(1,day,'08:01');await punch(4,day,'09:00');
 await punch(10,day,'09:00');await punch(11,day,'09:00');await punch(12,day,'09:00');
 const rows=async(at,roster=true)=>(await db.query('select * from inlist_v2_private.owner_presence_rows($1,$2,$3) order by employee_code',[org,roster,at])).rows;
 const morning=await rows(ts(day,'07:30'));assert(morning.some(r=>r.employee_code==='005'&&r.place==='ICU'));assert(morning.some(r=>r.employee_code==='006'&&r.place==='EMR'));assert(!morning.some(r=>r.employee_code==='008'));
 const noon=await rows(ts(day,'11:30'));assert.deepEqual(noon.map(r=>r.employee_code),['001','004','007']);assert.equal(noon[0].place,'ICU');assert.equal(noon[1].place,'Not assigned');assert.equal(noon[2].place,'GW');
 const evening=await rows(ts(day,'15:00'));assert.equal(evening.find(r=>r.employee_code==='007').place,'PVT');
 const noRoster=await rows(ts(day,'11:30'),false);assert(noRoster.every(r=>r.place===null&&r.place_key===null));
 const groups=(await db.query('select inlist_v2_private.owner_presence_departments($1,true,$2) groups',[org,ts(day,'11:30')])).rows[0].groups;assert.equal(groups.length,2);assert.equal(groups[0].department,'Nursing');assert.equal(groups[0].punched_in,2);assert.deepEqual(groups[0].places.map(p=>p.place).sort(),['GW','ICU']);
 await db.query("insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,branch_id,department) values($1,$2,'qa-now@example.invalid','013','Current QA Staff','employee',$3,'QA Now')",[mid(13),org,branch]);
 await db.query("insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source) values($1,$2,$3,now(),'in','biometric')",[org,mid(13),branch]);
 await db.query("select set_config('request.jwt.claim.sub',$1,false)",[owner]);
 const summary=(await db.query("select public.inlist_v2_dashboard($1,'summary','{}') v",[org])).rows[0].v;assert(Array.isArray(summary.presence_departments));assert(summary.allowed.includes('checked_in'));
 const list=async(oid,p)=>(await db.query('select public.inlist_v2_dashboard_presence($1,$2::jsonb) v',[oid,JSON.stringify(p)])).rows[0].v;
 const detail=await list(org,{department_key:'qa now',q:'013'});assert.equal(detail.rows.length,1);assert.equal(detail.rows[0].name,'Current QA Staff');assert.equal(detail.rows[0].employee_code,'013');assert(!('email' in detail.rows[0])&&!('department_key' in detail.rows[0]));await assert.rejects(()=>list(other,{department_key:'nursing'}),/owner required/);
 await db.query("insert into public.inlist_v2_members(id,org_id,employee_code,name,role,branch_id,department) select gen_random_uuid(),$1,'PAGE-'||lpad(i::text,3,'0'),'Page staff '||i,'employee',$2,'Paging QA' from generate_series(1,55) i",[org,branch]);
 await db.query("insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source) select org_id,id,branch_id,now(),'in','biometric' from public.inlist_v2_members where org_id=$1 and department='Paging QA'",[org]);
 const first=await list(org,{department_key:'paging qa'});assert.equal(first.rows.length,50);assert.equal(first.next,'PAGE-050');const second=await list(org,{department_key:'paging qa',after:first.next});assert.equal(second.rows.length,5);assert.equal(second.rows[0].employee_code,'PAGE-051');assert.equal(second.next,null);
 await db.query("update public.inlist_v2_organizations set features=array['attendance'] where id=$1",[org]);
 await assert.rejects(()=>list(org,{department_key:'nursing',place_key:'icu'}),/access denied/);
 await db.query("update public.inlist_v2_organizations set features=array['roster'] where id=$1",[org]);
 await assert.rejects(()=>list(org,{department_key:'nursing'}),/access denied/);
 await db.query("select set_config('request.jwt.claim.sub',$1,false)",[staff]);
 await assert.rejects(()=>list(org,{department_key:'nursing'}),/owner required/);
 assert.equal((await db.query("select has_function_privilege('anon','public.inlist_v2_dashboard_presence(uuid,jsonb)','execute') allowed")).rows[0].allowed,false);
 console.log('PASS: real normalized punches, duplicate IN, no-punch/OUT/old/foreign/inactive/trash exclusions, live night carry, double duty handoff, unassigned place, permission gating and drilldown');
}finally{await db.close();}
