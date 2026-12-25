import * as U from './ui.js';
const {E,btn,field,textarea,check,pill,table,form,fmt,today}=U;
export const canCreateOrganization=ctx=>ctx?.can_create_org===true;
export const registrationButton=ctx=>canCreateOrganization(ctx)?btn('Create organization','register-org','primary'):'';
export const registrationEmptyText=ctx=>canCreateOrganization(ctx)?'You have permission to create an organization or accept a verified invitation.':'No workspace membership yet. Ask your company owner to invite this email. New organization creation requires developer permission.';
const rpc=(api,action,data={})=>api.rpc('registration_permissions',{p_action:action,p_data:data});
const reason=()=>textarea('Audit reason','reason','','required minlength="3" maxlength="1000"');
const actions=(...x)=>'<div class="row wrap">'+x.join('')+'</div>';
export async function registrationAction(act,s,h){
 const [cmd,id]=act.split(':');if(!cmd.startsWith('registration-'))return false;
 if(s.org!==null)throw Error('Developer required');const {modal,api}=h;
 async function list(q='',after=''){
  const r=await rpc(api,'list',{q,after});s.dataState.registrationQuery={q,after,rows:r.rows};
  const box=U.$('#registration-results');if(!box)return;
  box.innerHTML='<div class="notice">'+r.rows.length+' permission entries · default creation is blocked.</div>'+table(['Verified login email','Permission','Creates left','Expires','Used','Action'],r.rows.map(x=>[E(x.email),pill(x.status==='allowed'?'enabled':x.status),E(x.remaining),E(x.expires_on||'No expiry'),E(x.used_count),actions(btn('Grant / change','registration-grant:'+encodeURIComponent(x.email)),btn('Audit','registration-audit:'+encodeURIComponent(x.email)),x.enabled?btn('Revoke','registration-revoke:'+encodeURIComponent(x.email),'danger'):'')]),'No permissions granted. Ordinary accounts cannot create an organization.')+actions(btn('First page','registration-page:first'),r.rows.length===50?btn('Next 50','registration-page:next'):'');
 }
 if(cmd==='registration-center'){
  modal('Organization creation permissions',form('<div class="notice dev-lock-notice"><strong>Default locked</strong> · only a verified developer can give an email permission to register new companies. Existing members continue to open their assigned workspaces. A one-company allowance is consumed after successful registration.</div>'+actions(btn('Grant creation permission','registration-grant','primary'))+field('Search permission by email','q','search','','maxlength="254"')+'<div id="registration-results">Loading…</div>','Search'),async v=>{await list(v.q||'');return false});await list();return true;
 }
 if(cmd==='registration-page'){
  const st=s.dataState.registrationQuery;if(!st)throw Error('Open registration permissions first');await list(st.q,id==='first'?'':st.rows.at(-1)?.email||'');return true;
 }
 if(cmd==='registration-grant'){
  const email=id?decodeURIComponent(id):'';
  modal('Allow organization creation',form('<div class="notice">Enter the exact email the person will verify on sign-in. The permission only applies to that verified login, not anyone else from their company. Granting again replaces their remaining quota. No email is sent automatically.</div>'+field('Verified login email','email','email',email,'required maxlength="254"')+field('Number of new companies allowed','quota','number',1,'required min="1" max="100"')+field('Permission expiry (optional)','expires_on','date','','min="'+today()+'"')+reason(),'Grant permission'),v=>rpc(api,'grant',{email:v.email,quota:Number(v.quota),expires_on:v.expires_on,reason:v.reason}));return true;
 }
 if(cmd==='registration-revoke'){
  const email=decodeURIComponent(id||'');
  modal('Revoke creation permission',form('<div class="notice warning">Remove unused company creation permission for <strong>'+E(email)+'</strong>. Existing companies and memberships will not be deleted or suspended.</div>'+check('Confirm revocation','confirm',false,'required')+reason(),'Revoke permission'),v=>{if(!v.confirm)throw Error('Confirm revocation');return rpc(api,'revoke',{email,reason:v.reason})});return true;
 }
 if(cmd==='registration-audit'){
  const email=decodeURIComponent(id||''),r=await rpc(api,'audit',{email});
  modal('Creation permission history · '+email,table(['Time (IST)','Action','Creates left','Expiry','Reason'],r.rows.map(x=>[E(fmt(x.created_at)),E(x.action),E(x.remaining??'—'),E(x.expires_on||'—'),E(x.reason)]),'No recorded changes')+actions(btn('Back to permissions','registration-center')));return true;
 }
 throw Error('Unknown registration control');
}
