import * as U from './ui.js';
import {makeIdCardPng} from './id-card-download.js';
import {renderIdCard,paintIdCardQR,cardShareUrl} from './id-card-render.js';
const {E,btn,field,textarea,select,check,form,today,toast}=U;
const call=(h,oid,action,data={})=>h.api.rpc('id_card',{p_org:oid,p_action:action,p_data:data});
const reason=()=>textarea('Audit reason','reason','','required minlength="3" maxlength="1000"');
const groups=[['','Not recorded'],...['A+','A-','B+','B-','AB+','AB-','O+','O-'].map(x=>[x,x])];
function stateFor(s){const st=s.dataState.idCard;if(!st||s.org!==null&&s.org!==st.oid)throw Error('Open the identity card first');return st;}
async function showCard(s,h,oid,mid){
 const r=await call(h,oid,'get',{member_id:mid});const own=s.org!==null&&s.data?.me?.id===mid;
 const st=s.dataState.idCard={oid,mid,record:r,own};const link=cardShareUrl(r.share_token);
 let controls='';
 if(r.can_share){
  if(link)controls='<div class="notice">Anyone with this link or QR can view this card only. No login or dashboard access is granted.</div>'+
    field('Shareable card link','id_card_url','url',link,'readonly autocomplete="off"')+
    '<div class="row">'+btn('Share link','idcard-share','primary')+btn('Copy link','idcard-copy')+btn('Show large QR','idcard-large-qr')+'</div>'+
    '<div class="row">'+btn('Change public visibility','idcard-visibility')+btn('Revoke link','idcard-revoke','danger')+'</div>';
  else controls=btn('Share ID card','idcard-visibility','primary')+'<p class="muted small">Create an optional public link and QR. No account information beyond the identity card is exposed.</p>';
 }else if(r.can_revoke&&r.is_shared)controls+='<div class="notice">This staff card has an active share link. Authorized Developer can revoke access.</div>'+btn('Revoke public link','idcard-revoke','danger');
 else if(own&&!r.sharing_allowed)controls+='<div class="notice warning">Public link sharing is locked by Developer.</div>';
 if(r.can_manage_access&&s.org===null&&!s.data?.regional)controls+='<div class="notice"><strong>Staff card: '+(r.card_enabled===false?'OFF':'ON')+'</strong> · Download permission: '+(r.download_allowed?'ON':'OFF')+'</div>'+btn('ID Card & Download permissions','idcard-access','primary');
 if(r.can_download===true)controls+=btn('Download ID card (PNG)','idcard-download','primary');
 if(r.can_edit)controls+='<div class="row">'+btn('Edit ID card details','idcard-edit','primary')+(s.org===null?btn('Edit official profile','dev-staff-profile:'+mid):'')+btn('Profile photo','photo-view:staff:'+oid+':'+mid)+'</div>';
 h.modal(r.card.role==='owner'?'Owner identity card':'Employee identity card',renderIdCard(r.card,link)+'<div class="idc-card-controls">'+controls+'</div>');
 paintIdCardQR(document.querySelector('#dialog'),link);
}
async function copyLink(link){
 if(!link)throw Error('Create the share link first');
 try{await navigator.clipboard.writeText(link);toast('ID card link copied');}
 catch{const input=document.querySelector('[name=id_card_url]');if(input){input.focus();input.select();try{if(document.execCommand('copy')){toast('ID card link copied');return;}}catch{}}toast('Select and copy the shown ID card link.');}
}
export async function idCardAction(act,s,h){
 const [cmd,oid,mid]=act.split(':');
 if(cmd!=='staff-id'&&!cmd.startsWith('idcard-'))return false;
 if(cmd==='staff-id'){
  if(!s.org||!s.data?.me)throw Error('Open your own profile first');
  await showCard(s,h,s.org,s.data.me.id);return true;
 }
 if(cmd==='idcard-view'){
  if(!oid||!mid||s.org!==null&&s.org!==oid)throw Error('Choose an authorized staff account');
  if(s.org===null)s.dataState.controlOrg=oid;
  await showCard(s,h,oid,mid);return true;
 }
 if(cmd==='idcard-company'){
  if(s.org!==null||s.data?.regional||!oid)throw Error('Master Developer required');
  const r=await call(h,oid,'company_access_get');
  const total=r.total_members||0;
  h.modal('ID Card & Download · All Staff', '<div class="notice">Company: '+E(r.company)+' · '+E(total)+' accounts including Owner. All Staff applies to existing and future staff; individual settings can override afterward. Turning ID cards OFF revokes existing public links/QRs.</div><div class="stack" style="margin-top:12px">'+
    '<div class="listitem"><span>ID Card: '+E(r.card_count)+' / '+E(total)+' ON</span>'+btn('All Staff '+(r.card_all?'ON':'OFF'),'idcard-company-set:'+oid+':card','primary')+'</div>'+
    '<div class="listitem"><span>Download permission: '+E(r.download_count)+' / '+E(total)+' ON</span>'+btn('All Staff '+(r.download_all?'ON':'OFF'),'idcard-company-set:'+oid+':download','primary')+'</div></div>');
  return true;
 }
 if(cmd==='idcard-company-set'){
  if(s.org!==null||s.data?.regional||!oid||!['card','download'].includes(mid))throw Error('Master Developer required');
  const rr=await call(h,oid,'company_access_get'),label=mid==='card'?'ID Card':'Download permission',value=mid==='card'?rr.card_all:rr.download_all;
  h.modal(label+' · All Staff',form('<div class="notice warning">This replaces individual '+E(label)+' settings for '+E(rr.total_members)+' accounts in '+E(rr.company)+', including Owner and future staff. The other permission is unchanged. '+(mid==='card'?'Turning OFF revokes existing public card links and QR codes.':'Download still requires ID Card ON.')+'</div>'+
    select('All Staff permission','enabled',[['on','ON for all staff'],['off','OFF for all staff']],value?'on':'off','required')+
    check('Confirm replacing individual settings for this permission','confirmed',false,'required')+reason(),'Save all staff permissions'),async v=>{
    if(s.org!==null||s.data?.regional||!v.confirmed||!['on','off'].includes(v.enabled))throw Error('Confirm All Staff change');
    await call(h,oid,'company_access_set',{method:mid,enabled:v.enabled==='on',confirmed:true,expected_version:rr.version,reason:v.reason});await idCardAction('idcard-company:'+oid,s,h);return false;
  });return true;
 }
 if(cmd==='idcard-branding'){
  if(s.org!==null||!oid)throw Error('Developer company profile permission required');
  const b=await call(h,oid,'branding_get');
  h.modal('ID Card Branding · '+b.company,form('<div class="notice">Uses the actual company name, uploaded company logo and staff profile photo. Set an optional unit/subtitle and the header colour for every card in this company.</div>'+field('Company subtitle / unit name','subtitle','text',b.subtitle||'','maxlength="180"')+field('Card header colour','accent','color',b.accent||'#8e182b','required')+reason(),'Save card branding'),async v=>call(h,oid,'branding_save',v));return true;
 }
 const st=stateFor(s),r=st.record,link=cardShareUrl(r.share_token);
 if(cmd==='idcard-back'){await showCard(s,h,st.oid,st.mid);return true;}
 if(cmd==='idcard-access'){
  if(s.org!==null||s.data?.regional||!r.can_manage_access)throw Error('Master Developer required');
  h.modal('ID Card & Download permissions',form('<p class="muted">'+E(r.card.name+' · '+r.card.employee_code)+'</p>'+check('Enable this employee’s ID card','card_enabled',r.card_enabled!==false)+check('Allow this employee to download ID card','download_allowed',r.download_allowed===true)+'<p class="muted small">OFF hides the staff card and revokes any existing public link or QR. Download permission only works while the card is ON. Master Developer can still view and download.</p>'+reason(),'Save permissions'),async v=>{
    await call(h,st.oid,'set_access',{member_id:st.mid,card_enabled:!!v.card_enabled,download_allowed:!!v.download_allowed,expected_updated_at:r.metadata?.updated_at||null,expected_company_version:r.company_access_version,reason:v.reason});await showCard(s,h,st.oid,st.mid);return false;
  });return true;
 }
 if(cmd==='idcard-download'){
  if(r.can_download!==true)throw Error('ID card download not permitted');
  // Recheck permission on server at click time, never export cached card data.
  const latest=await call(h,st.oid,'download',{member_id:st.mid});
  if(s.dataState.idCard!==st||s.org!==null&&(s.org!==st.oid||s.data?.me?.id!==st.mid))throw Error('Card workspace changed');
  const blob=await makeIdCardPng(latest.card,latest.share_token);
  if(s.dataState.idCard!==st||s.org!==null&&(s.org!==st.oid||s.data?.me?.id!==st.mid))throw Error('Card workspace changed');
  U.download('IN-LIST_ID_'+String(latest.card.employee_code||'card').replace(/[^a-z0-9_-]/gi,'_')+'.png',blob,'image/png');return true;
 }

 if(cmd==='idcard-visibility'){
  if(!r.can_share||!st.own)throw Error('Only the cardholder may enable their public link');
  h.modal('Share my digital ID card',form('<div class="notice warning">Anyone with the link or QR may see your company, name, employee ID, job details and profile photo, plus issue/validity dates if set. You can revoke the link at any time. Email/mobile and blood group are private unless you explicitly include them.</div>'+
   check('Include my email and mobile in the public card','include_contact',!!r.share_contact)+
   (r.card.blood_group?check('Include my recorded blood group in the public card','include_blood',!!r.share_blood):'')+
   check('I agree to share this identity card with anyone who has its link or QR','confirmed',false,'required'),r.is_shared?'Update public visibility':'Create public ID card link'),async v=>{
    if(!v.confirmed)throw Error('Confirm who can access this shared link');
    await call(h,st.oid,'share_enable',{member_id:st.mid,confirmed:true,include_contact:!!v.include_contact,include_blood:!!v.include_blood});await showCard(s,h,st.oid,st.mid);return false;
   });return true;
 }
 if(cmd==='idcard-share'){
  if(!link||!st.own)throw Error('Create your shareable card link first');
  if(navigator.share){try{await navigator.share({title:'IN-LIST Digital Identity Card',url:link});}catch(e){if(e?.name!=='AbortError')await copyLink(link);}}
  else await copyLink(link);return true;
 }
 if(cmd==='idcard-copy'){await copyLink(link);return true;}
 if(cmd==='idcard-large-qr'){
  if(!link||!st.own)throw Error('Create your shareable link first');
  h.modal('Scan to view identity card','<div class="center"><canvas class="idc-qr" width="360" height="360" style="width:min(270px,90%);height:auto" aria-label="Public ID card QR"></canvas><p class="muted">Scan with any phone camera; the card opens in Chrome or another browser.</p>'+btn('Back to card','idcard-back')+'</div>');
  paintIdCardQR(document.querySelector('#dialog'),link);return true;
 }
 if(cmd==='idcard-revoke'){
  if(!r.can_revoke)throw Error('Revocation permission required');
  h.modal('Revoke public identity card link',form('<div class="notice warning">The existing link and QR will immediately stop opening this card. The private profile and identity card are unchanged.</div>','Revoke link'),async()=>{await call(h,st.oid,'share_revoke',{member_id:st.mid});await showCard(s,h,st.oid,st.mid);return false;});return true;
 }
 if(cmd==='idcard-edit'){
  if(!r.can_edit)throw Error('Developer staff access permission required');const m=r.metadata||{};
  h.modal('Edit identity card details',form('<div class="notice">Name, employee ID, designation, department and profile photo come from the official staff profile. Card contact overrides do not change login credentials. Leave empty to use profile contact. Only enter verified identity details.</div>'+
   field('Date of issue (optional)','issued_on','date',m.issued_on||'')+field('Valid till (optional)','valid_until','date',m.valid_until||'')+
   select('Blood group (optional)','blood_group',groups,m.blood_group||'')+
   field('Card contact email (optional override)','contact_email','email',m.contact_email||'','maxlength="180"')+field('Card contact mobile (optional override)','contact_mobile','tel',m.contact_mobile||'','maxlength="35"')+
   check('Allow this cardholder to create a public link','sharing_allowed',r.sharing_allowed!==false)+
   '<p class="muted small">Disabling share permission revokes any active link. Editing contact or blood group overrides resets public visibility for those fields. The cardholder controls their own share link.</p>'+reason(),'Save card details'),async v=>{
    await call(h,st.oid,'save',{...v,member_id:st.mid,expected_updated_at:m.updated_at||null});await showCard(s,h,st.oid,st.mid);return false;
   });return true;
 }
 throw Error('Unknown identity card action');
}
