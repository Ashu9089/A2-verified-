import {multipartKey,validateMultipartMeta,decodePartPayload,encryptMultipartPart,decryptMultipartSet} from './backup-parts.js';
import * as U from './ui.js';
const {E,btn,field,textarea,check,form,table,toast}=U;
const enc=new TextEncoder(),dec=new TextDecoder('utf-8',{fatal:true});
export const BACKUP_TABLES=Object.freeze(["public.inlist_v2_organizations","public.inlist_v2_branches","public.inlist_v2_members","public.inlist_v2_punches","public.inlist_v2_rosters","public.inlist_v2_records","public.inlist_v2_requests","public.inlist_v2_files","public.inlist_v2_threads","public.inlist_v2_notifications","public.inlist_v2_audit","inlist_v2_private.appointment_letters","inlist_v2_private.appointment_audit","inlist_v2_private.branding","inlist_v2_private.company_announcements","inlist_v2_private.company_config_backups","inlist_v2_private.developer_punch_corrections","inlist_v2_private.id_card_branding","inlist_v2_private.id_card_metadata","inlist_v2_private.leave_lots","inlist_v2_private.leave_lapse","inlist_v2_private.leave_manager_permission","inlist_v2_private.leave_operations","inlist_v2_private.leave_policy","inlist_v2_private.leave_staff","inlist_v2_private.maintenance_windows","inlist_v2_private.organization_creation_audit","inlist_v2_private.payroll_audit","inlist_v2_private.profile_photo_audit","inlist_v2_private.profile_photos","inlist_v2_private.regional_developer_audit","inlist_v2_private.roster_import_audit","inlist_v2_private.swap_policy","inlist_v2_private.swap_staff","public.inlist_v2_messages","public.inlist_v2_email_outbox","inlist_v2_private.biometric_links","inlist_v2_private.biometric_inbox","inlist_v2_private.leave_use","inlist_v2_private.workflow_mail_scope"]);
export const BACKUP_TABLES_V2=Object.freeze([...BACKUP_TABLES,'inlist_v2_private.duty_shortage_rules']);
export const BACKUP_TABLES_V3=Object.freeze([...BACKUP_TABLES_V2,'inlist_v2_private.billing_settings','inlist_v2_private.billing_invoices','inlist_v2_private.staff_lifecycle','inlist_v2_private.support_tickets','inlist_v2_private.support_ticket_replies']);
export const BACKUP_TABLES_V4=Object.freeze([...BACKUP_TABLES_V3,'inlist_v2_private.hr_extension_permissions','inlist_v2_private.recruitment_vacancies','inlist_v2_private.recruitment_candidates','inlist_v2_private.branch_transfers']);
export const BACKUP_TABLES_V5=Object.freeze([...BACKUP_TABLES_V4,'inlist_v2_private.careers_publications','inlist_v2_private.careers_applications']);
export const BACKUP_TABLES_V6=Object.freeze([...BACKUP_TABLES_V5,'inlist_v2_private.directory_nodes']);
const magic=enc.encode('INLIST-BACKUP-V1\n'),iterations=600000,MAX=48*1024*1024;
function mustCrypto(){if(!globalThis.crypto?.subtle)throw Error('Secure browser required (HTTPS)');}
async function keyFor(password,salt){mustCrypto();const base=await crypto.subtle.importKey('raw',enc.encode(password),'PBKDF2',false,['deriveKey']);return crypto.subtle.deriveKey({name:'PBKDF2',salt,iterations,hash:'SHA-256'},base,{name:'AES-GCM',length:256},false,['encrypt','decrypt']);}
export function validateBackup(data,org){
 if(data?.format!=='inlist-company-backup'||![1,2,3,4,5,6].includes(data.version)||!data.company_id||(org&&data.company_id!==org)||!data.tables||!data.row_counts)throw Error('Invalid company backup');
 const expected=data.version===6?BACKUP_TABLES_V6:data.version===5?BACKUP_TABLES_V5:data.version===4?BACKUP_TABLES_V4:data.version===3?BACKUP_TABLES_V3:data.version===2?BACKUP_TABLES_V2:BACKUP_TABLES;const entries=Object.entries(data.tables);if(entries.length!==expected.length||Object.keys(data.row_counts).length!==entries.length||expected.some(k=>!Object.hasOwn(data.tables,k)))throw Error('Incomplete backup; no file will be saved');
 for(const [name,values] of entries)if(!Array.isArray(values)||data.row_counts[name]!==values.length)throw Error('Incomplete backup table: '+name);
 const company=data.tables['public.inlist_v2_organizations'];
 if(company.length!==1||company[0].id!==data.company_id||company[0].code!==data.company_code)throw Error('Company does not match backup');
 return data;
}
export async function encryptBackup(data,password){
 validateBackup(data);if(typeof password!=='string'||password.length<14)throw Error('Use a separate backup passphrase of at least 14 characters');
 const salt=crypto.getRandomValues(new Uint8Array(16)),iv=crypto.getRandomValues(new Uint8Array(12)),header=new Uint8Array(magic.length+28);
 header.set(magic);header.set(salt,magic.length);header.set(iv,magic.length+16);
 const plain=enc.encode(JSON.stringify(data));if(plain.length>MAX)throw Error('Backup too large for this download. Use a full database export.');
 try{const cipher=await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData:header,tagLength:128},await keyFor(password,salt),plain);return new Blob([header,cipher],{type:'application/octet-stream'});}finally{plain.fill(0)}
}
export async function decryptBackup(file,password){
 if(file.size<magic.length+28+16||file.size>MAX+128)throw Error('Invalid backup size');
 const b=new Uint8Array(await file.arrayBuffer()),head=b.slice(0,magic.length+28);
 if(!magic.every((x,i)=>x===head[i]))throw Error('Unsupported backup format');
 const salt=head.slice(magic.length,magic.length+16),iv=head.slice(magic.length+16);
 let plain;
 try{plain=new Uint8Array(await crypto.subtle.decrypt({name:'AES-GCM',iv,additionalData:head,tagLength:128},await keyFor(password,salt),b.slice(head.length)));}catch{throw Error('Incorrect backup password or damaged backup file')}
 try{return validateBackup(JSON.parse(dec.decode(plain)));}finally{plain.fill(0)}
}
// Local dry-run only: never issues an RPC or creates an import payload.
export function recoveryPreview(data,target){
 validateBackup(data);
 const tables=data.tables,t=k=>tables[k.startsWith('public.')||k.startsWith('inlist_v2_private.')?k:'public.inlist_v2_'+k]||[];
 const priv=k=>t('inlist_v2_private.'+k);
 const A=new Map(),warnings=new Map(),checkedRefs=new WeakMap();
 const issue=(group,msg,warning=false)=>{const m=warning?warnings:A,key=group+' · '+msg;m.set(key,(m.get(key)||0)+1);};
 const ids=rows=>new Set(rows.filter(r=>r&&r.id!=null).map(r=>String(r.id)));
 const members=ids(t('members')),branches=ids(t('branches')),files=ids(t('files')),threads=ids(t('threads')),notices=ids(t('notifications')),lots=ids(priv('leave_lots')),requests=ids(t('requests')),links=ids(priv('biometric_links')),letters=ids(priv('appointment_letters')),punches=ids(t('punches'));
 const indirect=new Set(['public.inlist_v2_messages','public.inlist_v2_email_outbox','inlist_v2_private.biometric_inbox','inlist_v2_private.leave_use','inlist_v2_private.workflow_mail_scope']);
 const own='public.inlist_v2_organizations';
 const ref=(r,k,set,group,required=false,warning=false)=>{
  const problem=r[k]==null||r[k]===''?(required?'missing '+k:''):!set.has(String(r[k]))?'unresolved '+k:'';
  if(!problem)return;const seen=checkedRefs.get(r)||new Set();const key=group+'|'+problem+'|'+warning;if(seen.has(key))return;seen.add(key);checkedRefs.set(r,seen);issue(group,problem,warning);
 };
 const object=r=>r&&typeof r==='object'&&!Array.isArray(r);
 for(const [name,rows] of Object.entries(tables)){
  const group=name.split('.').pop(),seen=new Set();
  for(const r of rows){
   if(!object(r)){issue(group,'invalid row');continue;}
   if(name!==own&&!indirect.has(name)&&r.org_id!==data.company_id)issue(group,'missing or foreign company ID');
   if(Object.hasOwn(r,'id')){
    if(r.id==null||r.id==='')issue(group,'missing record ID');
    else if(seen.has(String(r.id)))issue(group,'duplicate record ID');
    else seen.add(String(r.id));
   }
   // Historical audit records may reference deleted objects by design.
   if(Object.hasOwn(r,'member_id'))ref(r,'member_id',members,group,false,group.endsWith('_audit'));
   if(Object.hasOwn(r,'branch_id'))ref(r,'branch_id',branches,group,false,group.endsWith('_audit'));
  }
 }
 const dir=priv('directory_nodes').filter(object),dirById=new Map();
 for(const r of dir){ref(r,'member_id',members,'directory_nodes',true);ref(r,'parent_id',members,'directory_nodes');if(dirById.has(r.member_id))issue('directory_nodes','duplicate directory member');dirById.set(r.member_id,r);}
 for(const r of dir){const seen=new Set([r.member_id]);let parent=r.parent_id,depth=1;while(parent!=null){if(seen.has(parent)){issue('directory_nodes','directory cycle');break;}if(!dirById.has(parent)){issue('directory_nodes','unresolved directory parent');break;}if(++depth>8){issue('directory_nodes','hierarchy exceeds eight levels');break;}seen.add(parent);parent=dirById.get(parent).parent_id;}}
 for(const r of priv('staff_lifecycle').filter(object))ref(r,'member_id',members,'staff_lifecycle',true);
 const vacancies=ids(priv('recruitment_vacancies')),candidates=ids(priv('recruitment_candidates'));
 for(const r of priv('careers_publications').filter(object)){ref(r,'vacancy_id',vacancies,'careers_publications',true);if(r.published!==false||Object.hasOwn(r,'token'))issue('careers_publications','unsafe active public vacancy link');}
 for(const r of priv('careers_applications').filter(object)){ref(r,'vacancy_id',vacancies,'careers_applications',true);ref(r,'candidate_id',candidates,'careers_applications',true);if(r.cv_b64!=null&&(typeof r.cv_b64!=='string'||r.cv_b64.length>699052||r.cv_b64.length%4!==0||!r.cv_b64.startsWith('JVBERi0')||!/^[A-Za-z0-9+/]+={0,2}$/.test(r.cv_b64)))issue('careers_applications','invalid embedded candidate CV');}
 for(const r of priv('recruitment_candidates').filter(object))ref(r,'vacancy_id',vacancies,'recruitment_candidates',true);
 for(const r of priv('branch_transfers').filter(object)){ref(r,'member_id',members,'branch_transfers',true);ref(r,'from_branch',branches,'branch_transfers',true);ref(r,'to_branch',branches,'branch_transfers',true);ref(r,'from_manager',members,'branch_transfers',false,true);ref(r,'to_manager',members,'branch_transfers',false,true);}
 const tickets=ids(priv('support_tickets'));
 for(const r of priv('support_tickets').filter(object))ref(r,'member_id',members,'support_tickets',true);
 for(const r of priv('support_ticket_replies').filter(object)){ref(r,'ticket_id',tickets,'support_ticket_replies',true);ref(r,'author_member_id',members,'support_ticket_replies',false);}
 for(const r of priv('duty_shortage_rules').filter(object)){ref(r,'branch_id',branches,'duty_shortage_rules',true);ref(r,'manager_id',members,'duty_shortage_rules',false);}
 for(const r of t('members').filter(object)){ref(r,'manager_id',members,'members',false,true);}
 for(const r of t('punches').filter(object))ref(r,'member_id',members,'punches',true);
 for(const r of t('rosters').filter(object))ref(r,'member_id',members,'rosters',true);
 for(const r of t('threads').filter(object)){ref(r,'sender_id',members,'threads',true);ref(r,'recipient_id',members,'threads',true);}
 for(const r of t('messages').filter(object)){ref(r,'thread_id',threads,'messages',true);ref(r,'sender_id',members,'messages',true);}
 for(const r of t('email_outbox').filter(object)){ref(r,'notification_id',notices,'email_outbox',true);if(r.restore_send!==false||Object.hasOwn(r,'lease_id'))issue('email_outbox','unsafe replay capability');}
 for(const r of priv('workflow_mail_scope').filter(object))ref(r,'notification_id',notices,'workflow_mail_scope',true);
 for(const r of priv('biometric_inbox').filter(object))ref(r,'link_id',links,'biometric_inbox',true);
 for(const r of priv('biometric_links').filter(object))if(r.enabled!==false||Object.hasOwn(r,'token_hash'))issue('biometric_links','unsafe active connector capability');
 for(const r of priv('id_card_metadata').filter(object))if(r.sharing_allowed!==false||Object.hasOwn(r,'share_token'))issue('id_card_metadata','unsafe public share capability');
 for(const r of priv('leave_use').filter(object)){ref(r,'lot_id',lots,'leave_use',true);ref(r,'request_id',requests,'leave_use',true);}
 for(const r of priv('leave_lots').filter(object)){ref(r,'member_id',members,'leave_lots',true);if(!Number.isInteger(r.amount)||r.amount<1||!Number.isInteger(r.deducted)||r.deducted<0||r.deducted>r.amount)issue('leave_lots','invalid credit amount');}
 for(const r of priv('appointment_audit').filter(object))ref(r,'letter_id',letters,'appointment_audit',false,true);
 for(const r of priv('developer_punch_corrections').filter(object))ref(r,'punch_id',punches,'developer_punch_corrections',false,true);
 const base64=v=>typeof v==='string'&&v.length>0&&v.length%4===0&&/^[A-Za-z0-9+/]*={0,2}$/.test(v);
 let docs=0,photos=0,chatImages=0,signed=0,payroll=0;
 for(const r of t('files').filter(object)){docs++;if(!base64(r.content_b64))issue('files','missing or invalid embedded file bytes');}
 for(const r of t('records').filter(object)){if(r.data?.file_id&&!files.has(String(r.data.file_id)))issue('records','unresolved attachment file ID');if(['salary','payslip'].includes(r.kind)){payroll++;ref(r,'member_id',members,'payroll records',true);}}
 for(const r of priv('support_tickets').filter(object))if(r.screenshot_b64!=null&&(!base64(r.screenshot_b64)||r.screenshot_b64.length>204800))issue('support_tickets','invalid embedded screenshot');
 for(const r of t('messages').filter(object))if(r.image_b64!=null){chatImages++;if(!base64(r.image_b64))issue('messages','invalid embedded image bytes');}
 for(const r of priv('profile_photos').filter(object)){
  if(r.kind==='staff'){ref(r,'member_id',members,'profile_photos',true);if(r.subject_id!==r.member_id)issue('profile_photos','subject/member mismatch');}
  else if(r.kind!=='company'||r.subject_id!==data.company_id||r.member_id!=null)issue('profile_photos','invalid company photo subject');
  if(r.image_data!=null){photos++;if(typeof r.image_data!=='string'||!/^\\x(?:[0-9a-fA-F]{2})+$/.test(r.image_data))issue('profile_photos','missing or invalid embedded photo bytes');}
 }
 for(const r of priv('appointment_letters').filter(object)){
  ref(r,'member_id',members,'appointment_letters',true);
  if(r.state==='accepted'||r.accepted_at!=null){signed++;if(!Array.isArray(r.signature)||!r.signature.length||!r.letter_hash||!r.receipt_hash||!r.payload)issue('appointment_letters','incomplete signed receipt');}
 }
 const match=!!target?.id&&!!target?.code&&target.id===data.company_id&&target.code===data.company_code;
 return {match,sourceCode:data.company_code,createdAt:data.created_at,rows:Object.entries(data.row_counts),issues:[...A].map(([label,count])=>({label,count})),warnings:[...warnings].map(([label,count])=>({label,count})),attachments:{docs,photos,chatImages,signed,payroll}};
}
function recoveryHtml(data,target){
 const p=recoveryPreview(data,target),good=p.match&&!p.issues.length;
 return '<div class="notice '+(good?'':'warning')+'"><strong>'+E(!p.match?'BLOCKED — wrong company ID or code':p.issues.length?'BLOCKED — archive consistency issues':'Identity and local checks passed')+'</strong><p>Selected company: '+E(target.code)+' · '+E(target.id)+'<br>Archive company: '+E(data.company_code)+' · '+E(data.company_id)+'<br>Snapshot: '+E(p.createdAt)+'</p></div>'+
 '<div class="notice">Preview only. No data is restored, transferred or changed. Existing live rows may conflict; live keys and business-rule recalculation were not compared. A reviewed isolated restore, account reverification and device credential rotation are still required. Never replay notifications or public share tokens.</div>'+
 table(['Archived data','Count'],Object.entries(p.attachments).map(([k,n])=>[E(({docs:'Documents',photos:'Photos',chatImages:'Chat images',signed:'Signed receipts',payroll:'Salary / payslip records'})[k]),E(n)]))+
 (p.issues.length?table(['Blocking consistency issue','Count'],p.issues.map(x=>[E(x.label),E(x.count)])):'')+
 (p.warnings.length?table(['Historical links to review','Count'],p.warnings.map(x=>[E(x.label),E(x.count)])):'')+
 '<p><strong>Excluded from the logical archive:</strong> passwords and authentication, active QR/share tokens, live location, global/cross-company data, connector credentials, transient queues, schema/platform settings and external files. The manifest version identifies which tables are covered: V1 has 40, V2 has 41, V3 has 46, and V4 has 50, V5 has 52, and V6 has 53 including owner-curated directory hierarchy, recruitment publications (links revoked), applicant CVs and branch transfer history. Confidential employee feedback is excluded to protect reporter identity; platform database recovery is separate.</p>'+
 table(['Table','Archive rows'],p.rows.map(([k,n])=>[E(k.split('.').pop()),E(n)]));
}
async function saveEncrypted(file,name){U.download(name,file,'application/octet-stream');}
let exportRun=null,exportEpoch=0;
const partsRpc=(h,oid,action,p_data)=>h.api.rpc('company_backup_parts',{p_org:oid,p_action:action,p_data});
function validExportScope(s,run){return exportRun===run&&s.org===null&&!s.data?.regional&&s.data?.organizations?.some(o=>o.id===run.oid);}
export async function abandonBackupParts(){
 exportEpoch++;const run=exportRun;if(!run)return;exportRun=null;run.key=null;run.salt?.fill(0);
 try{await partsRpc(run.h,run.oid,'cancel',{backup_id:run.meta.backup_id});}catch{/* TTL purges an abandoned stage. */}
}
function renderPartProgress(s,h,run){
 const m=run.meta,i=run.next;
 h.modal('Encrypted multipart backup',form('<div class="notice"><strong>'+E(m.company_code)+'</strong><p>'+m.part_count+' parts · '+(m.total_bytes/1048576).toFixed(2)+' MiB complete snapshot · 4 MiB per part</p><p>Keep all files together. Temporary export expires at '+E(U.fmt(m.expires_at))+' IST.</p></div><p>'+E('Prepared '+(i-1)+' of '+m.part_count+' parts. Download one at a time. If a download is missing, restart the export; never mix parts from different exports.')+'</p><progress value="'+(i-1)+'" max="'+m.part_count+'"></progress><div id="backup-part-progress" class="muted"></div>'+btn('Cancel temporary export','dev-parts-cancel','danger'),'Download part '+i+' of '+m.part_count),async(v,f)=>{
  if(!validExportScope(s,run)||Date.parse(m.expires_at)<=Date.now())throw Error('Temporary export expired. Start again.');
  const box=f.querySelector('#backup-part-progress');if(box)box.textContent='Preparing encrypted part '+i+'…';
  let raw=null;
  try{
   const r=await partsRpc(h,run.oid,'part',{backup_id:m.backup_id,index:i});
   if(!validExportScope(s,run))throw Error('Export cancelled');raw=decodePartPayload(r,m,i);
   const file=await encryptMultipartPart(raw,m,i,run.key,run.salt);
   if(!validExportScope(s,run))throw Error('Export cancelled');
   const name='INLIST-'+String(m.company_code).replace(/[^a-zA-Z0-9_-]/g,'_')+'-'+String(m.created_at).slice(0,10)+'-'+m.backup_id.slice(0,8)+'-part'+String(i).padStart(2,'0')+'-of-'+String(m.part_count).padStart(2,'0')+'.inlistpart';
   await saveEncrypted(file,name);run.next++;
   if(run.next<=m.part_count){renderPartProgress(s,h,run);return false;}
   exportRun=null;run.key=null;run.salt.fill(0);
   let cleaned=true;try{await partsRpc(h,run.oid,'finish',{backup_id:m.backup_id});}catch{cleaned=false;}
   h.modal('Multipart backup files prepared','<div class="notice success"><strong>'+m.part_count+' encrypted parts prepared.</strong><p>Check Downloads for every part. Keep all files from this export and the separate passphrase securely. Run Recovery Preview with all parts selected to verify the complete set.</p></div>'+(cleaned?'':'<p class="muted">The temporary server stage expires automatically.</p>')+btn('Close','close-dialog','primary'));return false;
  }catch(e){if(box)box.textContent='Part not prepared. Retry while this export is active.';throw e;}finally{raw?.fill(0);}
 });
}
async function startMultipart(s,h,oid,passphrase,reason){
 if(exportRun)await abandonBackupParts();
 const attempt=++exportEpoch;const salt=crypto.getRandomValues(new Uint8Array(16)),key=await multipartKey(passphrase,salt);
 const meta=validateMultipartMeta(await partsRpc(h,oid,'start',{reason}));
 if(meta.company_id!==oid||typeof meta.company_code!=='string'||!Number.isFinite(Date.parse(meta.expires_at))) {
  await partsRpc(h,oid,'cancel',{backup_id:meta.backup_id}).catch(()=>{});throw Error('Company backup identity mismatch');
 }
 if(s.org!==null||s.data?.regional||exportEpoch!==attempt||!U.$('#dialog')?.open){await partsRpc(h,oid,'cancel',{backup_id:meta.backup_id}).catch(()=>{});throw Error('Company changed');}
 const run=exportRun={oid,h,meta,key,salt,next:1};renderPartProgress(s,h,run);
}
export async function developerBackupAction(act,s,h){
 const [cmd,id]=act.split(':');if(!['dev-full-backup','dev-verify-backup','dev-parts-cancel'].includes(cmd))return false;
 if(s.org!==null||s.data?.regional)throw Error('Master Developer required');
 if(cmd==='dev-parts-cancel'){await abandonBackupParts();h.modal('Temporary export cancelled','<p>No company records were changed. Already downloaded files remain on your device; an incomplete set is not a valid backup.</p>'+btn('Close','close-dialog'));return true;}
 if(cmd==='dev-full-backup'){
  const o=s.dataState.companyDetail?.company?.id===id?s.dataState.companyDetail.company:s.data?.organizations?.find(x=>x.id===id);
  if(!o)throw Error('Open a company first');
  h.modal('Secure full company backup',form('<div class="notice"><strong>'+E(o.name)+' · '+E(o.code)+'</strong><p>One consistent company snapshot (single file up to 40 MiB, multipart up to 120 MiB, subject to database headroom) of company settings, staff, biometric/attendance punches, roster, requests, salary and payslips, leave balances, appointment letters, documents and photos, chats, notifications, billing invoices, employee lifecycle, support tickets and audit history. All dates are included.</p></div><p class="muted">Only Master Developer; sign in within the last 15 minutes. The separate backup passphrase encrypts the download on this device. It is never sent to IN-LIST. Keep it securely offline. If lost, the backup cannot be unlocked.</p><p class="muted">This is a logical company archive, not a Supabase project backup. It excludes passwords, sessions, device credentials, active tokens, transient queues, other companies and external storage files. Restore is a separate reviewed recovery process, never automatic.</p>'+U.select('Backup format','backup_mode',[['single','Single encrypted file (up to 40 MiB)'],['parts','Encrypted parts (up to 120 MiB)']],'single')+field('Separate backup passphrase','password','password','','required minlength="14" maxlength="200" autocomplete="new-password"')+field('Repeat passphrase','repeat','password','','required minlength="14" maxlength="200" autocomplete="new-password"')+textarea('Audit reason','reason','','required minlength="3" maxlength="500"')+check('I will store the encrypted file and its passphrase safely and separately','confirmed',false,'required')+'<div id="backup-progress" class="muted"></div>', 'Create & download encrypted backup'),async(v,f)=>{
    if(!v.confirmed||v.password!==v.repeat||v.password.length<14)throw Error('Confirm backup and matching passphrases');mustCrypto();
    const progress=f.querySelector('#backup-progress');if(progress)progress.textContent='Preparing a complete snapshot…';
    try{
     if(v.backup_mode==='parts'){await startMultipart(s,h,id,v.password,v.reason);return false;}
     const data=validateBackup(await h.api.rpc('company_backup',{p_org:id,p_reason:v.reason}),id);
     if(progress)progress.textContent='Encrypting and verifying file…';
     const blob=await encryptBackup(data,v.password);
     // Verify complete, authenticated decryption before downloading.
     const copy=await decryptBackup(blob,v.password);if(copy.backup_id!==data.backup_id)throw Error('Backup verification failed');
     const name='INLIST-'+String(data.company_code).replace(/[^a-zA-Z0-9_-]/g,'_')+'-'+String(data.created_at).slice(0,10)+'-'+data.backup_id.slice(0,8)+'.inlistbak';
     await saveEncrypted(blob,name);f.reset();if(progress)progress.textContent='Verified encrypted file prepared. Check Downloads and keep an offline copy.';toast('Encrypted backup download started');return false;
    }catch(e){if(progress)progress.textContent='No backup downloaded.';throw e;}
    finally{for(const el of f.querySelectorAll('input[data-password-field]'))el.value='';v.password='';v.repeat='';}
   });return true;
 }
 const target=s.dataState.companyDetail?.company?.id===id?s.dataState.companyDetail.company:s.data?.organizations?.find(x=>x.id===id);
 if(!target?.id||!target?.code)throw Error('Open a company first');
 h.modal('Backup recovery preview',form('<div class="notice"><strong>'+E(target.name)+' · '+E(target.code)+'</strong><p>Check a saved .inlistbak or select ALL .inlistpart files from one export. Compare with the selected company. All checks stay on this device. Nothing is uploaded or restored.</p></div><label>Backup file(s)<input type="file" name="archive" accept=".inlistbak,.inlistpart" multiple required></label>'+field('Backup passphrase','password','password','','required maxlength="200" autocomplete="off"')+'<div id="backup-verify-result"></div>','Run recovery preview'),async(v,f)=>{
  const el=f.querySelector('#backup-verify-result');el.textContent='Verifying…';
  try{const files=Array.from(f.querySelector('[name=archive]').files);if(!files.length)throw Error('Choose backup');const head=new Uint8Array(await files[0].slice(0,magic.length).arrayBuffer());const single=files.length===1&&magic.every((x,i)=>head[i]===x);const data=validateBackup(single?await decryptBackup(files[0],v.password):await decryptMultipartSet(files,v.password));
   el.innerHTML=recoveryHtml(data,target);return false;
  }catch(e){el.textContent='Verification failed.';throw e;}finally{f.querySelector('[name=password]').value='';v.password='';}
 });return true;
}
