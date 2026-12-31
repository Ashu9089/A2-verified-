import assert from 'node:assert/strict';
import {webcrypto} from 'node:crypto';
if(!globalThis.crypto)globalThis.crypto=webcrypto;
import {BACKUP_TABLES,BACKUP_TABLES_V2,BACKUP_TABLES_V3,BACKUP_TABLES_V4,BACKUP_TABLES_V5,BACKUP_TABLES_V6,encryptBackup,decryptBackup,recoveryPreview,developerBackupAction} from '../developer-backup.js';
const org='test-company',code='IN-SYNTH',member='staff',branch='main',target={id:org,code,name:'Synthetic'};
const tables=Object.fromEntries(BACKUP_TABLES.map(k=>[k,[]])),add=(k,...rows)=>tables[k].push(...rows);
add('public.inlist_v2_organizations',{id:org,code});
add('public.inlist_v2_branches',{id:branch,org_id:org});
add('public.inlist_v2_members',{id:member,org_id:org,branch_id:branch});
add('public.inlist_v2_punches',{id:'p-in',org_id:org,member_id:member,branch_id:branch,direction:'in',punch_at:'2026-12-28T14:30:00Z'},{id:'p-out',org_id:org,member_id:member,branch_id:branch,direction:'out',punch_at:'2026-12-29T02:30:00Z'});
add('public.inlist_v2_rosters',{id:'night',org_id:org,member_id:member,work_date:'2026-12-28',start_at:'2026-12-28T14:30:00Z',end_at:'2026-12-29T02:30:00Z',published:true});
add('public.inlist_v2_requests',{id:'req',org_id:org,member_id:member,kind:'leave'});
add('inlist_v2_private.leave_lots',{id:'lot',org_id:org,member_id:member,amount:2,deducted:0});
add('inlist_v2_private.leave_use',{id:1,lot_id:'lot',request_id:'req',duty_date:'2026-12-30'});
add('public.inlist_v2_files',{id:'file',org_id:org,member_id:member,content_b64:'T0s='});
add('public.inlist_v2_records',{id:'pay',org_id:org,member_id:member,kind:'payslip',data:{file_id:'file',net:1234}});
add('inlist_v2_private.appointment_letters',{id:'letter',org_id:org,member_id:member,state:'accepted',signature:[[[1,1],[2,2]]],letter_hash:'hash-a',receipt_hash:'hash-b',payload:{test:true}});
add('inlist_v2_private.profile_photos',{org_id:org,kind:'staff',subject_id:member,member_id:member,image_data:'\\xffd8ffd9'});
add('inlist_v2_private.biometric_links',{id:'link',org_id:org,enabled:false});
add('inlist_v2_private.biometric_inbox',{id:'inbox',link_id:'link'});
add('inlist_v2_private.id_card_metadata',{org_id:org,member_id:member,sharing_allowed:false});
const data={version:1,format:'inlist-company-backup',company_id:org,company_code:code,backup_id:'synthetic',created_at:'2026-12-28T00:00:00Z',tables,row_counts:Object.fromEntries(Object.entries(tables).map(([k,v])=>[k,v.length]))};
const password='synthetic test passphrase never real';
const blob=await encryptBackup(data,password);
const decoded=await decryptBackup(blob,password);
let p=recoveryPreview(decoded,target);assert.equal(p.match,true);assert.deepEqual(p.issues,[]);assert.deepEqual(p.attachments,{docs:1,photos:1,chatImages:0,signed:1,payroll:1});
assert.equal(recoveryPreview(decoded,{id:org,code:'wrong'}).match,false);
assert.equal(recoveryPreview(decoded,{id:'other',code}).match,false);
const broken=structuredClone(decoded);broken.tables['inlist_v2_private.leave_use'][0].lot_id='missing';broken.tables['public.inlist_v2_punches'][0].org_id='other';broken.tables['inlist_v2_private.appointment_letters'][0].receipt_hash=null;broken.tables['inlist_v2_private.profile_photos'][0].image_data='invalid';
assert.equal(recoveryPreview(broken,target).issues.length,4);
let callback,html,apiCalls=0;
await developerBackupAction('dev-verify-backup:'+org,{org:null,data:{regional:false,organizations:[target]},dataState:{}},{modal:(title,body,cb)=>{assert.equal(title,'Backup recovery preview');assert.match(body,/Run recovery preview/);callback=cb;},api:{rpc:()=>apiCalls++}});
const output={innerHTML:'',textContent:''},pw={value:password};const input={files:[blob]};
await callback({password},{querySelector:q=>q==='#backup-verify-result'?output:q==='[name=archive]'?input:pw});
assert.match(output.innerHTML,/Identity and local checks passed/);assert.match(output.innerHTML,/No data is restored/);assert.equal(pw.value,'');assert.equal(apiCalls,0);
console.log('PASS recovery preview: encrypted synthetic chain; wrong ID/code, missing references and malformed attachment/receipt blocked; no RPC');

const v2=structuredClone(data);v2.version=2;v2.tables['inlist_v2_private.duty_shortage_rules']=[{id:'rule',org_id:org,branch_id:branch,manager_id:member}];v2.row_counts['inlist_v2_private.duty_shortage_rules']=1;
assert.equal(BACKUP_TABLES_V2.length,41);const d2=await decryptBackup(await encryptBackup(v2,password),password);assert.equal(d2.version,2);assert.deepEqual(recoveryPreview(d2,target).issues,[]);
d2.tables['inlist_v2_private.duty_shortage_rules'][0].branch_id='other';assert.ok(recoveryPreview(d2,target).issues.some(x=>x.label.includes('duty_shortage_rules')));console.log('PASS: prior V1 and new V2 manifest with staffing rule references');

const v3=structuredClone(v2);v3.version=3;
for(const k of BACKUP_TABLES_V3)if(!v3.tables[k]){v3.tables[k]=[];v3.row_counts[k]=0;}
v3.tables['inlist_v2_private.staff_lifecycle']=[{org_id:org,member_id:member}];
v3.tables['inlist_v2_private.support_tickets']=[{id:'ticket',org_id:org,member_id:member}];
v3.tables['inlist_v2_private.support_ticket_replies']=[{id:'reply',org_id:org,ticket_id:'ticket'}];
for(const [k,v] of Object.entries(v3.tables))v3.row_counts[k]=v.length;
assert.equal(BACKUP_TABLES_V3.length,46);
const d3=await decryptBackup(await encryptBackup(v3,password),password);assert.deepEqual(recoveryPreview(d3,target).issues,[]);
d3.tables['inlist_v2_private.support_ticket_replies'][0].ticket_id='foreign';
assert.ok(recoveryPreview(d3,target).issues.some(x=>x.label.includes('support_ticket_replies')));
console.log('PASS: V3 manifest includes all five business center tables, missing ticket reference blocks preview');

const v4=structuredClone(v3);v4.version=4;
for(const k of BACKUP_TABLES_V4)if(!v4.tables[k]){v4.tables[k]=[];v4.row_counts[k]=0;}
v4.tables['inlist_v2_private.recruitment_vacancies']=[{id:'job',org_id:org,branch_id:branch}];
v4.tables['inlist_v2_private.recruitment_candidates']=[{id:'candidate',org_id:org,vacancy_id:'job'}];
v4.tables['inlist_v2_private.branch_transfers']=[{id:'transfer',org_id:org,member_id:member,from_branch:branch,to_branch:branch}];
for(const [k,v] of Object.entries(v4.tables))v4.row_counts[k]=v.length;
assert.equal(BACKUP_TABLES_V4.length,50);assert.ok(!BACKUP_TABLES_V4.includes('inlist_v2_private.employee_feedback'));
const d4=await decryptBackup(await encryptBackup(v4,password),password);assert.deepEqual(recoveryPreview(d4,target).issues,[]);
d4.tables['inlist_v2_private.recruitment_candidates'][0].vacancy_id='foreign';assert.ok(recoveryPreview(d4,target).issues.some(x=>x.label.includes('recruitment_candidates')));
console.log('PASS: V4 50-table manifest, reference checks and confidential feedback exclusion');

const v5=structuredClone(v4);v5.version=5;
for(const k of BACKUP_TABLES_V5)if(!v5.tables[k]){v5.tables[k]=[];v5.row_counts[k]=0;}
v5.tables['inlist_v2_private.careers_publications']=[{org_id:org,vacancy_id:'job',published:false}];
v5.tables['inlist_v2_private.careers_applications']=[{org_id:org,vacancy_id:'job',candidate_id:'candidate',cv_b64:'JVBERi0xLjQKJSVFT0Y='}];
for(const [k,v] of Object.entries(v5.tables))v5.row_counts[k]=v.length;
assert.equal(BACKUP_TABLES_V5.length,52);
const d5=await decryptBackup(await encryptBackup(v5,password),password);assert.deepEqual(recoveryPreview(d5,target).issues,[]);
d5.tables['inlist_v2_private.careers_publications'][0].published=true;assert.ok(recoveryPreview(d5,target).issues.some(x=>x.label.includes('careers_publications')));
console.log('PASS: V5 publication and applicant records, active public capability blocked');

const v6=structuredClone(v5);v6.version=6;for(const k of BACKUP_TABLES_V6)if(!v6.tables[k]){v6.tables[k]=[];v6.row_counts[k]=0;}
v6.tables['inlist_v2_private.directory_nodes']=[{org_id:org,member_id:member,parent_id:null}];v6.row_counts['inlist_v2_private.directory_nodes']=1;
assert.equal(BACKUP_TABLES_V6.length,53);const d6=await decryptBackup(await encryptBackup(v6,password),password);assert.deepEqual(recoveryPreview(d6,target).issues,[]);
d6.tables['inlist_v2_private.directory_nodes'][0].parent_id=member;assert.ok(recoveryPreview(d6,target).issues.some(x=>x.label.includes('directory_nodes')));
console.log('PASS: V6 directory hierarchy and cycle check');
