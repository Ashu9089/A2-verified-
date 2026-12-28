import * as U from './ui.js';
const {E,btn,field,textarea,check,form,table,toast}=U;
const enc=new TextEncoder(),dec=new TextDecoder('utf-8',{fatal:true});
export const BACKUP_TABLES=Object.freeze(["public.inlist_v2_organizations","public.inlist_v2_branches","public.inlist_v2_members","public.inlist_v2_punches","public.inlist_v2_rosters","public.inlist_v2_records","public.inlist_v2_requests","public.inlist_v2_files","public.inlist_v2_threads","public.inlist_v2_notifications","public.inlist_v2_audit","inlist_v2_private.appointment_letters","inlist_v2_private.appointment_audit","inlist_v2_private.branding","inlist_v2_private.company_announcements","inlist_v2_private.company_config_backups","inlist_v2_private.developer_punch_corrections","inlist_v2_private.id_card_branding","inlist_v2_private.id_card_metadata","inlist_v2_private.leave_lots","inlist_v2_private.leave_lapse","inlist_v2_private.leave_manager_permission","inlist_v2_private.leave_operations","inlist_v2_private.leave_policy","inlist_v2_private.leave_staff","inlist_v2_private.maintenance_windows","inlist_v2_private.organization_creation_audit","inlist_v2_private.payroll_audit","inlist_v2_private.profile_photo_audit","inlist_v2_private.profile_photos","inlist_v2_private.regional_developer_audit","inlist_v2_private.roster_import_audit","inlist_v2_private.swap_policy","inlist_v2_private.swap_staff","public.inlist_v2_messages","public.inlist_v2_email_outbox","inlist_v2_private.biometric_links","inlist_v2_private.biometric_inbox","inlist_v2_private.leave_use","inlist_v2_private.workflow_mail_scope"]);
const magic=enc.encode('INLIST-BACKUP-V1\n'),iterations=600000,MAX=48*1024*1024;
function mustCrypto(){if(!globalThis.crypto?.subtle)throw Error('Secure browser required (HTTPS)');}
async function keyFor(password,salt){mustCrypto();const base=await crypto.subtle.importKey('raw',enc.encode(password),'PBKDF2',false,['deriveKey']);return crypto.subtle.deriveKey({name:'PBKDF2',salt,iterations,hash:'SHA-256'},base,{name:'AES-GCM',length:256},false,['encrypt','decrypt']);}
export function validateBackup(data,org){
 if(data?.format!=='inlist-company-backup'||data.version!==1||!data.company_id||(org&&data.company_id!==org)||!data.tables||!data.row_counts)throw Error('Invalid company backup');
 const entries=Object.entries(data.tables);if(entries.length!==BACKUP_TABLES.length||Object.keys(data.row_counts).length!==entries.length||BACKUP_TABLES.some(k=>!Object.hasOwn(data.tables,k)))throw Error('Incomplete backup; no file will be saved');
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
async function saveEncrypted(file,name){U.download(name,file,'application/octet-stream');}
export async function developerBackupAction(act,s,h){
 const [cmd,id]=act.split(':');if(!['dev-full-backup','dev-verify-backup'].includes(cmd))return false;
 if(s.org!==null||s.data?.regional)throw Error('Master Developer required');
 if(cmd==='dev-full-backup'){
  const o=s.dataState.companyDetail?.company?.id===id?s.dataState.companyDetail.company:s.data?.organizations?.find(x=>x.id===id);
  if(!o)throw Error('Open a company first');
  h.modal('Secure full company backup',form('<div class="notice"><strong>'+E(o.name)+' · '+E(o.code)+'</strong><p>One consistent archive (up to 40 MB of JSON data) of company settings, staff, biometric/attendance punches, roster, requests, salary and payslips, leave balances, appointment letters, documents and photos, chats, notifications and audit history. All dates are included.</p></div><p class="muted">Only Master Developer; sign in within the last 15 minutes. The separate backup passphrase encrypts the download on this device. It is never sent to IN-LIST. Keep it securely offline. If lost, the backup cannot be unlocked.</p><p class="muted">This is a logical company archive, not a Supabase project backup. It excludes passwords, sessions, device credentials, active tokens, transient queues, other companies and external storage files. Restore is a separate reviewed recovery process, never automatic.</p>'+field('Separate backup passphrase','password','password','','required minlength="14" maxlength="200" autocomplete="new-password"')+field('Repeat passphrase','repeat','password','','required minlength="14" maxlength="200" autocomplete="new-password"')+textarea('Audit reason','reason','','required minlength="3" maxlength="500"')+check('I will store the encrypted file and its passphrase safely and separately','confirmed',false,'required')+'<div id="backup-progress" class="muted"></div>', 'Create & download encrypted backup'),async(v,f)=>{
    if(!v.confirmed||v.password!==v.repeat||v.password.length<14)throw Error('Confirm backup and matching passphrases');mustCrypto();
    const progress=f.querySelector('#backup-progress');if(progress)progress.textContent='Preparing a complete snapshot…';
    try{
     const data=validateBackup(await h.api.rpc('company_backup',{p_org:id,p_reason:v.reason}),id);
     if(progress)progress.textContent='Encrypting and verifying file…';
     const blob=await encryptBackup(data,v.password);
     // Verify complete, authenticated decryption before downloading.
     const copy=await decryptBackup(blob,v.password);if(copy.backup_id!==data.backup_id)throw Error('Backup verification failed');
     const name='INLIST-'+String(data.company_code).replace(/[^a-zA-Z0-9_-]/g,'_')+'-'+String(data.created_at).slice(0,10)+'-'+data.backup_id.slice(0,8)+'.inlistbak';
     await saveEncrypted(blob,name);f.reset();if(progress)progress.textContent='Verified encrypted file prepared. Check Downloads and keep an offline copy.';toast('Encrypted backup download started');return false;
    }catch(e){if(progress)progress.textContent='No backup downloaded.';throw e;}
    finally{for(const el of f.querySelectorAll('input[type=password]'))el.value='';v.password='';v.repeat='';}
   });return true;
 }
 h.modal('Verify encrypted backup',form('<p>Check your saved .inlistbak file and passphrase entirely on this device. Nothing is uploaded or restored.</p><label>Backup file<input type="file" name="archive" accept=".inlistbak" required></label>'+field('Backup passphrase','password','password','','required maxlength="200" autocomplete="off"')+'<div id="backup-verify-result"></div>','Verify backup'),async(v,f)=>{
  const el=f.querySelector('#backup-verify-result');el.textContent='Verifying…';
  try{const file=f.querySelector('[name=archive]').files[0];if(!file)throw Error('Choose backup');const data=await decryptBackup(file,v.password);
   el.innerHTML='<div class="notice"><strong>Integrity verified</strong><p>'+E(data.company_code)+' · '+E(data.created_at)+'</p></div>'+table(['Table','Rows'],Object.entries(data.row_counts).map(([k,n])=>[E(k.split('.').pop()),E(n)]));return false;
  }catch(e){el.textContent='Verification failed.';throw e;}finally{f.querySelector('[name=password]').value='';v.password='';}
 });return true;
}
