import {NavigationHistory,routeKey} from './navigation-history.js';
import {ensureChat,pollChat,chatInput,chatFile,chatAction,restoreChatPeer} from './chat-center.js';
import {ensureCompanyDirectory,companyDirectoryAction} from './company-directory.js';
import {staffHomeEnabled,staffBottomHtml,staffHomeHeader,updateStaffClock} from './staff-home.js';
import {ensureHRExtensions,clearHRExtensionFlags} from './hr-extensions.js';
import {clearEmployeeFeedbackState} from './employee-feedback.js';
import {ensureBiometricHealth,biometricHealthAction} from './biometric-health.js';
import {shortageVisible,loadDutyShortage} from './duty-shortage.js';
import {clearEmployeeImport} from './employee-import.js';
import {developerBackupAction,abandonBackupParts} from './developer-backup.js';
import {developerNotificationAction} from './developer-notifications.js';
import {developerAppointmentAction} from './developer-appointments.js';
import {appointmentAction,ensureAppointmentHome,clearAppointmentTransient} from './appointment-center.js';
import {clearRosterImport} from './roster-import.js';
import {updateDashboardClock,loadDashboardOverview,loadManagerPresence} from './dashboard.js';
import {managerDutyPlacesAllowed} from './owner-access.js';
import {payrollAction,ensurePayrollHome,payrollChange} from './payroll-center.js';
import {photoAction,ensureProfilePhotos} from './photos.js';
import {serviceAction,announcementHtml,maintenanceBadge,overlayHtml} from './maintenance.js';
import {canCreateOrganization,registrationButton,registrationEmptyText} from './registration.js';
import {platformSearch} from './platform.js';
import {loadDeveloperCompany} from './developer.js';
import {ensureCalendar,changeCalendar,searchCalendarStaff,invalidateCalendars,fetchVisibleCalendar} from './calendar.js';
import * as API from './api.js';
import * as UI from './ui.js';
import {renderScreen,handleAction,navFor,screenLabels} from './modules.js';
const {E,$,all,brand,field,select,btn,values,toast,empty,title}=UI;
const app=$('#app'),dialog=$('#dialog'),serviceDialog=$('#service-overlay');
let installEvent=null;
window.addEventListener('beforeinstallprompt',e=>{e.preventDefault();installEvent=e;});
window.addEventListener('appinstalled',()=>{installEvent=null;localStorage.setItem('inlist-installed','1');document.querySelectorAll('[data-act=install-app]').forEach(e=>e.remove());toast('IN-LIST installed');});
const installBtn=()=>window.matchMedia('(display-mode: standalone)').matches||navigator.standalone||localStorage.getItem('inlist-installed')==='1'?'':btn('Install app','install-app');
let ctx=null,snap=null,org=null,page='dashboard',authMode='login',authEmail='',authBusy=false,thread=null,filter='',month='',dataState={},polling=false,uiEpoch=0;
// Availability uses a small server-side status RPC (not the workforce snapshot).
let serviceStatus=null,pickerStatus=[],connectionIssue=false,serviceEpoch=0,serviceBusy=false,marqueePaused=false,booting=false;
let overlayKey='';
const navHistory=new NavigationHistory();
let lastRoute=null,navRestoring=false,navPending=null,navHasPending=false;
const peerCodes=new Map();
const chatHooks=()=>({api:API,render:renderApp,modal});
function recordRoute(route){
 lastRoute=route;
 if(!navRestoring){const current=navHistory.current();if(current?.overlay==='menu'&&routeKey(current.route)===routeKey(route)&&!$('.side')?.classList.contains('open'))navHistory.closeOverlay('menu');else navHistory.record(route);}
}
function workspaceRoute(){
 const detail=org===null&&page==='organizations'?dataState.companyDetail?.company?.id:null;
 const peer=org&&page==='chat'?dataState.chatV90?.peer:null;
 if(peer?.id)peerCodes.set(org+':'+peer.id,peer.employee_code||'');
 return {kind:'app',org,page,company:detail||null,peer:peer?.id||null};
}
function closeMenu(){ $('.side')?.classList.remove('open');$('.overlay')?.classList.remove('open');}
function clearNavigationScope(route){peerCodes.clear();navHistory.reset(route);if(route)lastRoute=route;}
async function openDeveloperWorkspace(){
 clearHRExtensionFlags(state);clearBusinessCenters();await stopSharing();org=null;snap=null;resetService();
 page='dashboard';filter='';thread=null;delete dataState.tablePages;delete dataState.companyDetail;delete dataState.controlOrg;delete dataState.chatV90;
 await reload();
}
// Restore only an authorized view within the current session. Do not replay
// actions such as approvals, punch submission, password reset or modal forms.
async function restoreHistoryEntry(entry){
 if(dialog.open)dialog.close();closeMenu();
 const target=entry?.route;
 if(!API.currentSession()){
  if(API.recoveryPending()){
   if(target?.kind==='auth'&&target.mode==='reset'){renderAuth('reset');return;}
   await API.cancelRecovery();
  }
  const safe=target?.kind==='auth'&&['login','signup','forgot','verify','recovery'].includes(target.mode)?target.mode:'login';
  if(!$('#auth-form')||authMode!==safe)renderAuth(safe);else lastRoute={kind:'auth',mode:safe};
  return;
 }
 // A prior login entry or obsolete generation must never sign out or reopen an older account/workspace.
 if(!target||target.kind!=='app'){
  if(lastRoute?.kind!=='picker'||!ctx||snap)await loadContext(false);
  else lastRoute={kind:'picker'};
  return;
 }
 if(!ctx){await loadContext(false);}
 if(!ctx||!API.currentSession())return;
 // If the same base route is already visible, Back simply dismisses its popup/menu.
 if(snap&&routeKey(workspaceRoute())===routeKey(target))return;
 if(target.org===null){
  if(!ctx.developer){await loadContext(false);return;}
  if(org!==null||!snap)await openDeveloperWorkspace();
 }else{
  if(!ctx.memberships?.some(m=>m.org_id===target.org)){await loadContext(false);return;}
  if(org!==target.org||!snap)await openWorkspace(target.org);
 }
 if(!snap||org!==target.org||activeWindow())return;
 const allowed=navFor(snap,org===null).some(n=>n[0]===target.page);
 if(!allowed){await go('dashboard');toast('This screen is no longer available',true);return;}
 if(org===null){
  if(target.page==='organizations'&&target.company){
   if(!snap.organizations?.some(o=>o.id===target.company)){delete dataState.companyDetail;delete dataState.controlOrg;await go('organizations');return;}
   // Fetch fresh authorization-scoped detail, never restore a cached staff record.
   dataState.companyDetail=await loadDeveloperCompany(API,target.company);
   dataState.controlOrg=target.company;
  }else{delete dataState.companyDetail;delete dataState.controlOrg;}
 }
 if(target.page==='chat'&&org){
  if(page==='chat'&&dataState.chatV90?.peer&&!target.peer){await chatAction('chat-back',state,chatHooks());return;}
  if(page!=='chat')await go('chat');
  if(target.peer&&dataState.chatV90?.peer?.id!==target.peer){
   const code=peerCodes.get(org+':'+target.peer)||snap.members?.find(m=>m.id===target.peer)?.employee_code||'';
   try{await restoreChatPeer(state,chatHooks(),target.peer,code);}catch{if(dataState.chatV90?.peer)await chatAction('chat-back',state,chatHooks());toast('Conversation is no longer available',true);}
  }else if(!target.peer)renderApp();
  return;
 }
 if(page!==target.page)await go(target.page);else renderApp();
}
window.addEventListener('popstate',event=>{
 navPending=navHistory.current(event.state);navHasPending=true;
 if(navRestoring)return;
 void (async()=>{navRestoring=true;try{
  while(navHasPending){const target=navPending;navHasPending=false;try{await restoreHistoryEntry(target);}catch(err){toast(err.message||'Unable to return to this screen',true);if(API.currentSession()&&ctx){if(snap)renderApp();else await loadContext(false);}else renderAuth('login');}
   // Forward to a dismissed popup deliberately returns to its base view, never a stale form.
   if(!navHasPending&&lastRoute&&(target?.overlay||!target||routeKey(target.route)!==routeKey(lastRoute)))navHistory.replace(lastRoute);
  }
 }finally{navRestoring=false;}})();
});

// Email's View Details link carries only an opaque notification ID, never a login token.
// Resolve it server-side after sign-in; a different user's link reveals nothing.
let linkedNotice=new URLSearchParams(globalThis.location?.search||'').get('notification');
if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(linkedNotice||''))linkedNotice=null;
function clearLinkedNotice(){linkedNotice=null;const q=new URLSearchParams(location.search||'');q.delete('notification');history.replaceState(history.state,'',location.pathname+(q.size?'?'+q.toString():'')+(location.hash||''));}
async function openLinkedNotice(){
 if(!linkedNotice)return false;
 const id=linkedNotice;let target;
 try{
  target=await API.rpc('notification_link',{p_id:id});
  if(!ctx?.memberships?.some(m=>m.org_id===target.org_id)||target.notification?.id!==id)throw Error('Notification unavailable');
  await openWorkspace(target.org_id);
  if(!snap||org!==target.org_id||activeWindow())return true;
  await go('notifications');
  if(page!=='notifications')throw Error('Notification unavailable');
  const n=target.notification;
  const rd=await API.action('notification_read',org,{id});
  if(org!==target.org_id)return true;
  snap.notification_unread=rd.unread;for(const v of snap.notifications||[]){if(v.id===id)v.read_at=rd.read_at}
  renderApp();
  modal(n.title,'<div class="inbox-detail"><time class="muted">'+E(UI.fmt(n.created_at))+' IST</time><div class="inbox-body">'+E(n.body)+'</div></div><div class="row end">'+btn('Close','close-dialog')+'</div>');
  clearLinkedNotice();return true;
 }catch(e){
  if(e.network||e.status>=500||e.message==='INLIST_MAINTENANCE'){toast('This notification is temporarily unavailable. Open the email link again when the service returns.',true);return true;}
  clearLinkedNotice();toast('This notification is unavailable for your account.',true);return false;
 }
}

function activeWindow(){return org?serviceStatus?.maintenance:null}
function showServiceOverlay(){
 const kind=navigator.onLine===false?'offline':connectionIssue?'connection':activeWindow()?'maintenance':'';
 const key=kind+JSON.stringify(kind==='maintenance'?activeWindow():null);
 if(!kind){if(serviceDialog.open)serviceDialog.close();overlayKey='';return;}
 if(overlayKey!==key){serviceDialog.innerHTML=overlayHtml(kind,activeWindow());overlayKey=key;}
 if(!serviceDialog.open)serviceDialog.showModal();
}
serviceDialog.addEventListener('cancel',e=>e.preventDefault());
function serviceBanner(){return '<div id="service-announcement">'+(org&&page==='dashboard'?announcementHtml(serviceStatus?.announcement,marqueePaused):'')+'</div>'}
function updateBanner(){const el=$('#service-announcement');if(!el)return;const h=org&&page==='dashboard'?announcementHtml(serviceStatus?.announcement,marqueePaused):'';if(el.innerHTML!==h)el.innerHTML=h;}
function resetService(){serviceEpoch++;serviceBusy=false;serviceStatus=null;pickerStatus=[];connectionIssue=false;marqueePaused=false;showServiceOverlay();}
function maintenanceFor(id){return pickerStatus.find(x=>x.org_id===id)?.maintenance||null}
async function checkService(resume=true,strict=false){
 if(navigator.onLine===false){showServiceOverlay();return false;}
 if(!ctx||!API.currentSession()){connectionIssue=false;showServiceOverlay();return true;}
 if(serviceBusy&&!strict)return !activeWindow();
 const epoch=++serviceEpoch,oid=org,previous=activeWindow(),oldNotice=serviceStatus?.announcement,context=ctx;
 serviceBusy=true;
 try{
  const result=await API.rpc('service_status',{p_org:oid});
  if(epoch!==serviceEpoch||oid!==org||ctx!==context)return false;
  connectionIssue=false;
  if(!oid){const next=result.organizations||[],changed=JSON.stringify(next)!==JSON.stringify(pickerStatus);pickerStatus=next;serviceStatus=null;if(changed&&!snap)renderPicker();}
  else{
   serviceStatus=result;
   if(snap?.org&&result.punch_permissions&&typeof result.punch_permissions.geo==='boolean'&&typeof result.punch_permissions.qr==='boolean'&&(snap.punch_permissions?.geo!==result.punch_permissions.geo||snap.punch_permissions?.qr!==result.punch_permissions.qr)){snap.punch_permissions=result.punch_permissions;if(!dialog.open&&!result.maintenance)patchLiveScreen();}
   if(snap?.org&&result.support_permissions&&typeof result.support_permissions.ticket==='boolean'&&typeof result.support_permissions.whatsapp==='boolean'&&JSON.stringify(snap.support_permissions)!==JSON.stringify(result.support_permissions)){snap.support_permissions=result.support_permissions;if(!result.support_permissions.ticket&&dataState.supportTickets&&dialog.open){dialog.close();delete dataState.supportTickets;}if(!dialog.open&&!result.maintenance)patchLiveScreen();}
   if(snap?.org&&result.id_card_permissions&&typeof result.id_card_permissions.enabled==='boolean'&&typeof result.id_card_permissions.download==='boolean'&&JSON.stringify(snap.id_card_permissions)!==JSON.stringify(result.id_card_permissions)){snap.id_card_permissions=result.id_card_permissions;if(!result.id_card_permissions.enabled&&dataState.idCard?.own&&dialog.open){dialog.close();delete dataState.idCard;}if(!dialog.open&&!result.maintenance&&page==='profile')patchLiveScreen();}
   if(result.maintenance){if(dialog.open)dialog.close();if(dataState.shareTimer){clearInterval(dataState.shareTimer);dataState.shareTimer=null;API.action('location_stop',oid).catch(()=>{});}snap=null;}
   if(JSON.stringify(oldNotice)!==JSON.stringify(result.announcement)){marqueePaused=false;updateBanner();}
  }
  showServiceOverlay();
  if(oid&&previous&&!activeWindow()&&resume){await reload();}
  return !activeWindow();
 }catch(err){if(epoch===serviceEpoch){if(err.network||err.status>=500||navigator.onLine===false){connectionIssue=true;showServiceOverlay();}else if(strict)throw err;}return false;}
 finally{if(epoch===serviceEpoch)serviceBusy=false;}
}
function clearBusinessCenters(){clearEmployeeFeedbackState(state);delete dataState.recruitment;delete dataState.branchTransfer;delete dataState.branchTransferList;delete dataState.branchTransferSession;delete dataState.smartRoster;delete dataState.supportTickets;delete dataState.supportAccess;delete dataState.lifecycle;delete dataState.billing;}
async function openWorkspace(id){clearHRExtensionFlags(state);clearBusinessCenters();clearRosterImport(state);clearAppointmentTransient(state);delete dataState.apptHome;delete dataState.apptStudio;await stopSharing();resetService();delete dataState.dashboardDetails;delete dataState.profilePics;delete dataState.payHome;delete dataState.payStudio;delete dataState.inbox;delete dataState.monthlyPayroll;delete dataState.tablePages;org=id;snap=null;page='dashboard';filter='';try{if(await checkService(false,true))await reload();}catch(e){if(e.message==='INLIST_MAINTENANCE'||e.network)return;org=null;resetService();renderPicker();throw e;}}
async function retryService(){
 if(navigator.onLine===false){showServiceOverlay();return;}
 if(API.recoveryPending()||authBusy){connectionIssue=false;showServiceOverlay();return;}
 if(!ctx&&API.currentSession()){connectionIssue=false;showServiceOverlay();await boot();return;}
 if(!ctx){connectionIssue=false;showServiceOverlay();if(!$('#auth-form'))await boot();return;}
 const hasSnapshot=!!snap,oid=org;const ready=await checkService(false,true);if(ready&&oid&&!hasSnapshot&&org===oid)await reload();
}
window.addEventListener('offline',()=>{connectionIssue=false;showServiceOverlay()});
window.addEventListener('online',()=>{retryService().catch(e=>toast(e.message,true))});
window.addEventListener('inlist-network-error',()=>{connectionIssue=true;showServiceOverlay()});
window.addEventListener('inlist-maintenance',()=>{checkService(true,true).catch(()=>{})});
document.addEventListener('visibilitychange',()=>{if(document.hidden){UI.maskPasswordFields(document);return;}if(!document.hidden){if(connectionIssue)retryService().catch(()=>{});else checkService().catch(()=>{});}});
setInterval(()=>{if(!document.hidden&&navigator.onLine!==false){if(connectionIssue||!ctx&&API.currentSession())retryService().catch(()=>{});else if(ctx)checkService().catch(()=>{});}},15000);
export const state={get data(){return snap},get ctx(){return ctx},get org(){return org},get page(){return page},get thread(){return thread},set thread(v){thread=v},get filter(){return filter},set filter(v){filter=v},get month(){return month},set month(v){month=v},dataState};
dialog.addEventListener('close',()=>{if(!dialog.open){UI.maskPasswordFields(dialog,{clear:true});void abandonBackupParts();}clearBusinessCenters();clearRosterImport(state);clearAppointmentTransient(state);clearEmployeeImport(state);if(!navRestoring&&!dialog.open)navHistory.closeOverlay('dialog');});
export function modal(title,html,cb){dialog.innerHTML='<div class="modal-body"><div class="modal-head"><h2>'+E(title)+'</h2><button data-act="close-dialog" aria-label="Close">×</button></div>'+html+'</div>';if(!dialog.open){if(!navRestoring&&lastRoute)navHistory.overlay(lastRoute,'dialog');dialog.showModal();}const f=$('#modal-form',dialog);if(f&&cb)f.onsubmit=async e=>{e.preventDefault();const submit=f.querySelector('[type=submit]');if(submit)submit.disabled=true;try{const v=values(f);UI.maskPasswordFields(f);const result=await cb(v,f);if(result!==false){dialog.close();await reload();toast('Saved successfully');}}catch(err){toast(err.message,true)}finally{if(submit)submit.disabled=false}};}
export async function run(name,data={},message='Saved successfully',refresh=true){const result=await API.action(name,org,data);if(refresh)await reload();if(message)toast(message);return result}
export async function reload(){uiEpoch++;delete dataState.apptHome;const oid=org,context=ctx;const loaded=await API.snapshot(oid);if(oid!==org||ctx!==context||activeWindow())return;if(oid&&loaded.me?.role==='owner'){try{loaded.overview=await loadDashboardOverview(API,oid)}catch(e){console.warn('Overview unavailable',e.message)}}else if(oid&&managerDutyPlacesAllowed(loaded)){try{loaded.manager_presence=await loadManagerPresence(API,oid)}catch{loaded.manager_presence=null}}if(oid!==org||ctx!==context||activeWindow())return;if(page==='dashboard'&&shortageVisible({org:oid,data:loaded,dataState})){try{loaded.shortages=await loadDutyShortage(API,oid)}catch{loaded.shortages=null}}if(oid!==org||ctx!==context||activeWindow())return;snap=loaded;if(org===null&&dataState.companyDetail){dataState.companyDetail=await loadDeveloperCompany(API,dataState.companyDetail.company.id)}invalidateCalendars(state);renderApp();}
export async function go(next){if(page==='chat'&&next!=='chat')delete dataState.chatV90;if(next==='directory'&&page!==next)delete dataState.companyDirectory;if(next==='appointments'&&page!==next)delete dataState.apptHome;if(next==='payroll'&&page!==next)delete dataState.payHome;if(next==='profile'&&page!==next)delete dataState.dashboardDetails;delete dataState.profilePics;if(next==='notifications'&&page!==next)delete dataState.inbox;page=next;filter='';delete dataState.tablePages;thread=null;renderApp();window.scrollTo({top:0});}
function authShell(html){app.innerHTML='<div class="auth-layout"><aside class="auth-visual">'+brand()+'<div><h1>Workforce management, simplified.</h1><p>One secure workspace for attendance, rosters, leave, payroll and your people.</p><div class="auth-pills"><span>Biometric ready</span><span>Role-based access</span><span>Verified email</span></div></div><footer class="small">IN-LIST • Secure workforce portal</footer></aside><main class="auth-main">'+html+'<div class="row center">'+installBtn()+'</div></main></div>'}
function renderAuth(mode=authMode){authMode=mode;const back=btn('Back to sign in','auth-login');let h='',body='',submit='';
 if(mode==='login'){h='Welcome back';body='<p class="muted">Sign in using your verified email. Choose your organization after login.</p>'+field('Email address','email','email',authEmail,'required autocomplete="email"')+field('Password','password','password','','required autocomplete="current-password"')+'<div class="row space">'+UI.check('Remember this device','remember',false)+'<button type="button" class="link" data-act="auth-forgot">Forgot password?</button></div>';submit='Sign in'}
 if(mode==='signup'){h='Create your account';body='<p class="muted">Accept an invitation using the matching verified email. New company registration requires developer permission.</p>'+field('Email address','email','email',authEmail,'required autocomplete="email"')+field('Create password','password','password','','required minlength="10" autocomplete="new-password"')+field('Confirm password','confirm','password','','required minlength="10" autocomplete="new-password"')+UI.check('I agree to use my organization-approved email and handle workforce data responsibly.','agree',false,'required');submit='Send verification code'}
 if(mode==='verify'){h='Verify your email';body='<p class="muted">Enter the code sent to '+E(authEmail)+'. If the message contains a confirmation link, you may also use it.</p>'+field('Email verification code','code','text','','required inputmode="numeric" autocomplete="one-time-code"')+'<button type="button" class="link" data-act="resend">Resend verification email</button>';submit='Verify email'}
 if(mode==='forgot'){h='Reset password';body='<p class="muted">Enter your registered email to request a secure recovery code.</p>'+field('Email address','email','email',authEmail,'required autocomplete="email"');submit='Send recovery code'}
 if(mode==='recovery'){h='Enter recovery code';body='<p class="muted">Check '+E(authEmail)+' for the code or recovery link.</p>'+field('Email code','code','text','','required inputmode="numeric" autocomplete="one-time-code"');submit='Verify recovery code'}
 if(mode==='reset'){h='Create new password';body=field('New password','password','password','','required minlength="10" autocomplete="new-password"')+field('Confirm password','confirm','password','','required minlength="10" autocomplete="new-password"');submit='Update password'}
 recordRoute({kind:'auth',mode});
 authShell('<form class="auth-form" id="auth-form"><div class="stack"><h1>'+h+'</h1></div>'+body+'<button type="submit" class="btn primary wide">'+submit+'</button>'+(mode==='login'?'<p class="muted">New to IN-LIST? <button type="button" class="link" data-act="auth-signup">Create account</button></p>':back)+'</form>');
 $('#auth-form').onsubmit=async e=>{e.preventDefault();if(authBusy)return;authBusy=true;const f=e.target,v=values(f),b=f.querySelector('[type=submit]');UI.maskPasswordFields(f);b.disabled=true;try{
 if(mode==='login'){authEmail=v.email.trim().toLowerCase();await API.signIn(authEmail,v.password,v.remember);clearNavigationScope({kind:'picker'});await loadContext()}
 if(mode==='signup'){authEmail=v.email.trim().toLowerCase();if(v.password!==v.confirm)throw Error('Passwords do not match');const r=await API.signUp(authEmail,v.password);if(r.access_token){API.saveSession(r);clearNavigationScope({kind:'picker'});await loadContext()}else renderAuth('verify');toast('Check your email for the verification message')}
 if(mode==='verify'){await API.verify(authEmail,v.code.trim(),'signup');clearNavigationScope({kind:'picker'});await loadContext()}
 if(mode==='forgot'){authEmail=v.email.trim().toLowerCase();await API.recover(authEmail);renderAuth('recovery');toast('If registered, a recovery email has been requested')}
 if(mode==='recovery'){await API.verify(authEmail,v.code.trim(),'recovery');renderAuth('reset')}
 if(mode==='reset'){if(v.password!==v.confirm)throw Error('Passwords do not match');if(v.password.length<10)throw Error('Use at least 10 characters');await API.updatePassword(v.password);renderAuth('login');toast('Password updated. Sign in again.');}
 }catch(err){toast(err.message,true);if(mode==='reset'&&!API.recoveryPending())renderAuth('forgot');if(mode==='login'&&/email.*confirm/i.test(err.message)){renderAuth('verify')}}finally{authBusy=false;b.disabled=false}};
}
async function stopSharing(){if(dataState.shareTimer){clearInterval(dataState.shareTimer);dataState.shareTimer=null;if(org)try{await API.action('location_stop',org)}catch{}}}
async function loadContext(autoMaintenance=true){delete dataState.chatV90;delete dataState.companyDirectory;if(API.recoveryPending()){renderAuth('reset');return;}clearHRExtensionFlags(state);clearBusinessCenters();clearRosterImport(state);clearAppointmentTransient(state);delete dataState.apptHome;delete dataState.apptStudio;await stopSharing();org=null;snap=null;ctx=null;resetService();filter='';delete dataState.profilePics;delete dataState.payHome;delete dataState.payStudio;delete dataState.tablePages;delete dataState.inbox;delete dataState.monthlyPayroll;delete dataState.companyDetail;delete dataState.controlRows;delete dataState.controlOrg;delete dataState.devAttendance;ctx=await API.context();org=null;snap=null;renderPicker();await checkService(false,true);if(await openLinkedNotice())return;if(autoMaintenance&&!ctx.developer&&ctx.memberships.length===1&&maintenanceFor(ctx.memberships[0].org_id))await openWorkspace(ctx.memberships[0].org_id);}
function renderPicker(){if(!ctx){renderAuth('login');return;}recordRoute({kind:'picker'});app.innerHTML='<header class="topbar">'+brand()+'<div class="spacer"></div><span class="desktop-only">'+E(ctx.email)+'</span>'+installBtn()+btn('Sign out','logout')+'</header><main class="org-picker"><div class="topline"><div><h1>Choose your workspace</h1><p class="subtitle">Your verified email controls your access.</p></div>'+registrationButton(ctx)+'</div><div class="stack">'+(ctx.developer?'<div class="card row space"><div><h2>'+E(ctx.developer_regional&&!ctx.developer_master?'Regional Developer Console':'Master Developer Console')+'</h2><p class="muted">'+E(ctx.developer_regional&&!ctx.developer_master?'Assigned cities, companies and features':'Platform, limits, features and subscriptions')+'</p></div>'+btn('Open console','open-dev','primary')+'</div>':'')+ctx.memberships.map(m=>'<div class="card row space"><div><h2>'+E(m.organization)+'</h2><p class="muted">'+E(m.code)+' · '+E(title(m.role))+'</p>'+maintenanceBadge(maintenanceFor(m.org_id))+'</div>'+btn(maintenanceFor(m.org_id)?'View maintenance':'Open workspace','open-org:'+m.org_id,'primary')+'</div>').join('')+ctx.invitations.map(i=>'<div class="card row space"><div><h2>'+E(i.organization)+'</h2><p class="muted">Invitation · '+E(title(i.role))+'</p></div>'+btn('Join organization','join:'+i.org_id,'primary')+'</div>').join('')+(!ctx.memberships.length&&!ctx.invitations.length&&!ctx.developer?empty(registrationEmptyText(ctx)): '')+'</div></main>'}
const staffMobileLayout=()=>staffHomeEnabled(snap,org===null)&&!!window.matchMedia?.("(max-width:760px) and (pointer:coarse)")?.matches;
function renderApp(){uiEpoch++;if(!snap)return renderPicker();const dev=org===null, nav=navFor(snap,dev);if(!nav.some(n=>n[0]===page))page=nav[0][0];const me=snap.me,info=snap.org;const unseen=snap.notification_unread??(snap.notifications?.filter(n=>!n.read_at).length||0);const staff=staffMobileLayout(),home=staff&&page==='dashboard';const mobile=dev?nav.slice(0,4):['dashboard','attendance','roster','notifications','more'].map(id=>nav.find(n=>n[0]===id)).filter(Boolean);app.innerHTML='<header class="topbar'+(home?' staff-topbar':'')+'">'+(home?staffHomeHeader(nav,unseen,me):'')+'<button class="btn menu-btn" data-act="menu" aria-label="Open menu">☰</button>'+brand()+'<div class="orghead">'+E(dev?(snap.regional?'Regional Developer':'Master Developer'):info.name)+'<small>'+E(dev?(snap.regional?'Assigned company access':'Platform administration'):info.code+' · '+title(me.role))+'</small></div><div class="spacer"></div><div class="topdate desktop-only">'+E(new Date().toLocaleDateString('en-IN',{timeZone:'Asia/Kolkata',weekday:'short',day:'numeric',month:'short',year:'numeric'}))+'</div>'+(!dev?btn('🔔'+(unseen?' '+unseen:''),'nav:notifications'):'')+'<button class="btn" data-act="workspaces" aria-label="Switch workspace">↔ <span class="desktop-only">Workspace</span></button><button class="btn" data-act="logout" aria-label="Sign out">↪</button></header><div class="overlay" data-act="menu"></div><aside class="side"><div class="nav-caption">'+E(dev?'Platform':'Workspace · '+title(me.role))+'</div>'+nav.filter(([id])=>staff||id!=='requests').map(([id,label,icon])=>'<button class="navitem '+(page===id?'active':'')+'" data-act="nav:'+E(id)+'"><span class="navicon">'+E(icon)+'</span>'+E(label)+(id==='notifications'&&unseen?'<span class="count">'+unseen+'</span>':'')+'</button>').join('')+(staff?'<button class="navitem staff-mobile-only" data-act="workspaces">↔ Switch workspace</button><button class="navitem staff-mobile-only" data-act="logout">↪ Sign out</button>':'')+'<div class="spacer"></div><div class="nav-caption">IN-LIST V2 · Connected</div></aside><main class="main'+(home?' staff-home-main':'')+'" id="main">'+serviceBanner()+renderScreen(state)+'</main><nav class="mobile-bottom'+(staff?' staff-bottom':'')+'">'+(staff?staffBottomHtml(nav,state,page):mobile.map(([id,label,icon])=>'<button class="'+(page===id?'active':'')+'" data-act="nav:'+E(id)+'"><span>'+E(icon)+'</span>'+E(label)+'</button>').join(''))+'</nav>';
 recordRoute(workspaceRoute());
 if(page==='chat')ensureChat(state,{api:API,render:renderApp,modal});
 const searchBox=$('#search');if(searchBox){searchBox.value=filter;if(dev)applySearch();}
 ensureHRExtensions(state,API,refreshHrScreen);ensureDashboardShortage();
 if(!dev){ensureCalendar(state,API,renderApp);ensureProfilePhotos(state,API,renderApp);ensureCompanyDirectory(state,API,renderApp);ensurePayrollHome(state,API,renderApp);ensureAppointmentHome(state,API,renderApp);}else ensureBiometricHealth(state,API,patchLiveScreen);
}
document.addEventListener('pointerdown',e=>{if(e.target.closest('[data-act="password-toggle"]')&&document.activeElement?.hasAttribute('data-password-field'))e.preventDefault()});
document.addEventListener('click',async e=>{const b=e.target.closest('[data-act]');if(!b||b.disabled||navRestoring)return;uiEpoch++;let act=b.dataset.act;try{
 if(act==='password-toggle'){UI.togglePassword(b);return}
 if(act==='service-retry'){await retryService();return}
 if(act==='service-workspaces'){await loadContext(false);showServiceOverlay();return}
 if(act==='service-logout'){await stopSharing();await API.logout();clearNavigationScope({kind:'auth',mode:'login'});for(const k of Object.keys(dataState))delete dataState[k];ctx=null;snap=null;org=null;resetService();renderAuth('login');return}
 if(act==='service-marquee-pause'){marqueePaused=!marqueePaused;updateBanner();return}
 if(activeWindow()||navigator.onLine===false||connectionIssue)return;
 if(act==='install-app'){if(installEvent){await installEvent.prompt();await installEvent.userChoice;installEvent=null;}else{modal('Install IN-LIST','<div class="stack"><p>Android / Chrome or Edge: open the browser menu and select <strong>Install app</strong> or <strong>Add to Home screen</strong>.</p><p>iPhone / Safari: tap Share, then Add to Home Screen.</p><p class="muted">Use the HTTPS website. Attendance, salary and document sync require an internet connection.</p></div>');}return}
 if(act==='close-dialog'){clearBusinessCenters();clearRosterImport(state);clearEmployeeImport(state);dialog.close();return}
 if(act.startsWith('auth-')){if(authBusy)return;const m=act.slice(5);if(API.recoveryPending()&&m!=='reset')await API.cancelRecovery();renderAuth(m==='developer'?'login':m);return}
 if(act==='resend'){b.disabled=true;await API.resend(authEmail);toast('Verification email requested');return}
 if(act==='logout'){await stopSharing();await API.logout();clearNavigationScope({kind:'auth',mode:'login'});for(const k of Object.keys(dataState))delete dataState[k];ctx=null;snap=null;org=null;resetService();renderAuth('login');return}
 if(act==='workspaces'){await loadContext();return}
 if(act==='register-org'){ctx=await API.context();if(!canCreateOrganization(ctx)){renderPicker();throw Error('Organization creation is locked. Ask the developer for permission.')}modal('Register your organization',UI.form(field('Organization name','name','text','','required maxlength="150"')+field('Your full name','person','text','','required')+select('Organization type','type',['Hospital','Clinic','School','College','Company','Factory','Warehouse','Hotel','Other'],'Hospital'),'Create organization'),async v=>{const r=await API.action('register_org',null,v);ctx=await API.context();resetService();org=r.id;page='dashboard'});return}
 if(act==='open-dev'){clearNavigationScope({kind:'picker'});await openDeveloperWorkspace();return}
 if(act.startsWith('open-org:')){clearNavigationScope({kind:'picker'});await openWorkspace(act.split(':')[1]);return}
 if(act.startsWith('join:')){await API.action('join',act.split(':')[1]);await loadContext();return}
 if(act==='menu'){const side=$('.side');if(side?.classList.contains('open')){closeMenu();navHistory.closeOverlay('menu');}else{side?.classList.add('open');$('.overlay')?.classList.add('open');if(lastRoute)navHistory.overlay(lastRoute,'menu');}return}
 if(act.startsWith('table-page:')){const [,key,num]=act.split(':');if(/^\d+$/.test(key)&&/^\d+$/.test(num)){(dataState.tablePages??={})[key]=Number(num);patchLiveScreen()}return}
 if(act==='chat-back'&&page==='chat'&&dataState.chatV90?.peer&&navHistory.parentIs({...workspaceRoute(),peer:null})){history.back();return}
 if(act==='dev-back'&&page==='organizations'&&dataState.companyDetail&&navHistory.parentIs({...workspaceRoute(),company:null})){history.back();return}
 if(act.startsWith('nav:')){const target=act.slice(4);if(navFor(snap,org===null).some(n=>n[0]===target)){await go(target)}else{toast('This feature is not enabled for your role or plan',true)}return}
 if(await biometricHealthAction(act,state,{api:API,modal}))return;
 if(await developerBackupAction(act,state,{api:API,modal}))return;
 if(await developerNotificationAction(act,state,{api:API,modal,render:renderApp}))return;
 if(await developerAppointmentAction(act,state,{api:API,modal,render:renderApp}))return;
 if(await appointmentAction(act,state,{api:API,modal,render:renderApp}))return;
 if(await payrollAction(act,state,{api:API,modal,render:renderApp}))return;
 if(await companyDirectoryAction(act,state,{api:API,modal,render:renderApp,toast}))return;
 if(await photoAction(act,state,{api:API,modal}))return;
 if(await serviceAction(act,state,{api:API,modal}))return;
 await handleAction(act,state,{modal,run,reload,go,render:renderApp,renderQuiet:patchLiveScreen,api:API});
 }catch(err){if(err.message!=='INLIST_MAINTENANCE')toast(err.message,true)}finally{if(b.isConnected)b.disabled=false}});
let searchTimer;
function applySearch(){const q=($('#search')?.value||'').toLowerCase(),status=$('#company-filter')?.value||'all';all('[data-search-row]').forEach(r=>r.hidden=!r.textContent.toLowerCase().includes(q)||(r.dataset.companyStatus&&(status==='all'?r.dataset.companyStatus==='archived':r.dataset.companyStatus!==status)));}document.addEventListener('input',e=>{uiEpoch++;if(chatInput(state,{api:API,render:renderApp,modal},e.target))return;if(snap&&org&&e.target.dataset.calendarField==='staff-search'&&searchCalendarStaff(state,e.target))return;if(e.target.id==='search'){filter=e.target.value;delete dataState.tablePages;if($('#main [data-table-window]')){clearTimeout(searchTimer);searchTimer=setTimeout(()=>{if($('#search')?.value===filter&&$('#main [data-table-window]'))patchLiveScreen()},120)}else applySearch()}if(e.target.id==='platform-search')platformSearch(e.target.value)});document.addEventListener('change',e=>{if(e.target.id==='company-filter')applySearch()});
document.addEventListener('change',e=>{uiEpoch++;if(chatFile(e.target))return;if(payrollChange(e.target,state))return;if(snap&&org&&e.target.dataset.calendarKind&&changeCalendar(state,e.target)){renderApp();return}if(e.target.id==='month'){month=e.target.value;renderApp()}});
window.addEventListener('unhandledrejection',e=>{e.preventDefault();toast(e.reason?.message||'Unexpected error',true)});
async function boot(){if(booting)return;booting=true;try{const type=API.consumeRedirect();if(type==='recovery'||API.recoveryPending()){renderAuth('reset');showServiceOverlay();return}if(navigator.onLine===false){if(!API.currentSession())renderAuth('login');showServiceOverlay();return;}if(API.currentSession()){await loadContext();return}renderAuth('login')}catch(e){if(e.network||e.status>=500||navigator.onLine===false){connectionIssue=true;showServiceOverlay();return;}if([400,401,403].includes(e.status)&&!API.currentSession())API.saveSession(null);toast(e.message,true);renderAuth('login')}finally{booting=false}}
boot();
if('serviceWorker'in navigator&&location.protocol!=='file:')navigator.serviceWorker.register('sw.js',{updateViaCache:'none'}).catch(()=>{});
setInterval(async()=>{if(!snap||activeWindow()||navigator.onLine===false||connectionIssue||dialog.open||document.hidden||polling||page!=='chat')return;polling=true;try{await pollChat(state,{api:API,render:renderApp,modal});}finally{polling=false}},2500);
document.addEventListener('keydown',e=>{if(e.key==='Enter'&&!e.isComposing&&e.target.id==='chat-text'){e.preventDefault();document.querySelector('[data-act="chat-send"]')?.click();}});

// Update live values in place: unchanged DOM nodes, scroll, filters and focus stay intact.
function patchLiveNode(oldNode,newNode){
 if(oldNode.isEqualNode(newNode))return;
 if(oldNode.nodeType!==newNode.nodeType||oldNode.nodeName!==newNode.nodeName){oldNode.replaceWith(newNode.cloneNode(true));return;}
 if(oldNode.nodeType!==1){oldNode.nodeValue=newNode.nodeValue;return;}
 for(const a of [...oldNode.attributes])if(!newNode.hasAttribute(a.name))oldNode.removeAttribute(a.name);
 for(const a of [...newNode.attributes])if(oldNode.getAttribute(a.name)!==a.value)oldNode.setAttribute(a.name,a.value);
 const before=[...oldNode.childNodes],after=[...newNode.childNodes];
 const id=n=>n.nodeType===1?(n.getAttribute('id')||n.getAttribute('data-act')||''):'';
 // Only replace children of the smallest changed group when its structure differs.
 if(before.length!==after.length||before.some((n,i)=>id(n)!==id(after[i]))){oldNode.replaceChildren(...after.map(n=>n.cloneNode(true)));return;}
 before.forEach((n,i)=>patchLiveNode(n,after[i]));
}
function patchLiveScreen(){
 const main=$('#main');if(!main)return;
 const temp=document.createElement('template');temp.innerHTML='<main class="main'+(staffMobileLayout()&&page==='dashboard'?' staff-home-main':'')+'" id="main">'+serviceBanner()+renderScreen(state)+'</main>';
 const next=temp.content.firstElementChild;
 // Preserve typed search and chosen status filter even if a row is added.
 const q=$('#search')?.value||'',status=$('#company-filter')?.value||'all';
 const active=document.activeElement,focused=active?.closest?.('[data-act]')?.dataset.act;
 const pos={x:window.scrollX,y:window.scrollY,main:main.scrollTop};
 patchLiveNode(main,next);
 const bottom=document.querySelector('.mobile-bottom.staff-bottom');
 if(bottom){const fragment=document.createElement('template');fragment.innerHTML=staffBottomHtml(navFor(snap,false),state,page);const acts=el=>[...el.querySelectorAll('button[data-act]')].map(b=>b.dataset.act).join('|');if(acts(bottom)!==acts(fragment.content)){const key=document.activeElement?.dataset.act;bottom.replaceChildren(fragment.content);if(key)[...bottom.querySelectorAll('[data-act]')].find(b=>b.dataset.act===key)?.focus({preventScroll:true});}}

 if($('#search'))$('#search').value=q;if($('#company-filter'))$('#company-filter').value=status;if(q||status!=='all')applySearch();
 const unseen=snap.notification_unread??(snap.notifications?.filter(n=>!n.read_at).length||0);
 const bell=document.querySelector('.topbar > [data-act="nav:notifications"]');if(bell){const v='🔔'+(unseen?' '+unseen:'');if(bell.textContent!==v)bell.textContent=v;}const staffBell=document.querySelector('.staff-mobile-header [data-act="nav:notifications"]');if(staffBell){staffBell.setAttribute('aria-label','Notifications'+(unseen?' ('+unseen+' unread)':''));const dot=staffBell.querySelector('i');if(unseen&&!dot)staffBell.append(document.createElement('i'));else if(!unseen&&dot)dot.remove();}
 const nav=document.querySelector('.side [data-act="nav:notifications"]');if(nav){let badge=nav.querySelector('.count');if(unseen){if(!badge){badge=document.createElement('span');badge.className='count';nav.append(badge);}if(badge.textContent!==String(unseen))badge.textContent=String(unseen);}else badge?.remove();}
 if(focused&&!active.isConnected){[...main.querySelectorAll('[data-act]')].find(n=>n.dataset.act===focused)?.focus({preventScroll:true});}
 if(main.scrollTop!==pos.main)main.scrollTop=pos.main;if(window.scrollX!==pos.x||window.scrollY!==pos.y)window.scrollTo(pos.x,pos.y);
}
// Fetch staffing summary only when the company module is allowed, including the initial flag load.
function ensureDashboardShortage(){
 if(!snap||!org||page!=='dashboard'||activeWindow())return;
 if(!shortageVisible(state)){delete snap.shortages;return;}
 const current=snap,oid=org,actor=snap.me.id;
 if(current.shortages!==undefined||dataState.shortagePending===current)return;
 dataState.shortagePending=current;
 loadDutyShortage(API,oid).then(res=>{
  if(snap===current&&org===oid&&snap.me.id===actor&&shortageVisible(state)){current.shortages=res;if(page==='dashboard')patchLiveScreen();}
 }).catch(()=>{if(snap===current&&shortageVisible(state))current.shortages=null;})
 .finally(()=>{if(dataState.shortagePending===current)delete dataState.shortagePending;});
}
function refreshHrScreen(){ensureDashboardShortage();patchLiveScreen();}
async function refreshLive(){
 if(!snap||!org||activeWindow()||navigator.onLine===false||connectionIssue||dialog.open||document.hidden||polling||!['notifications','geo','dashboard','attendance','roster'].includes(page)||document.activeElement?.matches?.('input,select,textarea,[contenteditable=true]'))return;
 polling=true;const epoch=uiEpoch,oid=org,screen=page,old=snap;
 const accept=()=>epoch===uiEpoch&&org===oid&&page===screen&&snap===old&&!dialog.open&&!document.hidden&&!document.activeElement?.matches?.('input,select,textarea,[contenteditable=true]');
 try{
  if(screen==='notifications'){
   const cached=dataState.inbox,st=cached?.org===oid&&cached?.member===snap.me.id?cached:null;
   const res=await API.action('notification_list',oid,{month:st?.month||'',before_time:st?.cursor?.created_at||'',before_id:st?.cursor?.id||''});
   if(!accept())return;
   const unchanged=JSON.stringify(st?.rows||snap.notifications)===JSON.stringify(res.rows)&&snap.notification_unread===res.unread;
   snap.notification_unread=res.unread;if(st)st.rows=res.rows;else snap.notifications=res.rows;
   // Refresh relative timestamps without replacing the page or losing scroll.
   if(!unchanged||res.rows.length)patchLiveScreen();return;
  }
  const incoming=await API.snapshot(oid);if(!accept())return;
  if(incoming.me?.role==='owner'){try{incoming.overview=await loadDashboardOverview(API,oid);}catch{incoming.overview=null;}}else if(managerDutyPlacesAllowed(incoming)){try{incoming.manager_presence=await loadManagerPresence(API,oid)}catch{incoming.manager_presence=null}}
  if(!accept())return;
  if(screen==='dashboard'&&shortageVisible({org:oid,data:incoming,dataState})){try{incoming.shortages=await loadDutyShortage(API,oid)}catch{incoming.shortages=null}}
  if(!accept())return;
  if(screen==='attendance'||screen==='roster')await fetchVisibleCalendar(state,API,screen,accept);
  if(!accept())return;
  const oldNav=navFor(old,false).map(n=>n[0]).join('|'),newNav=navFor(incoming,false).map(n=>n[0]).join('|');
  snap=incoming;
  if(screen==='dashboard'&&JSON.stringify(old)===JSON.stringify(incoming)){ensureHRExtensions(state,API,refreshHrScreen);ensureDashboardShortage();return;}
  // Only a role or feature permission change requires a structural full render.
  if(oldNav!==newNav||old.me?.role!==incoming.me?.role||old.org?.name!==incoming.org?.name){renderApp();return;}
  patchLiveScreen();
  ensureCalendar(state,API,renderApp);ensureHRExtensions(state,API,refreshHrScreen);ensureDashboardShortage();
 }catch{}finally{polling=false;}
}
setInterval(refreshLive,30000);
setInterval(()=>{if(ctx&&snap&&org===null&&!dialog.open&&!document.hidden&&!connectionIssue&&navigator.onLine!==false&&!activeWindow()&&!document.activeElement?.matches?.('input,select,textarea,[contenteditable=true]'))ensureBiometricHealth(state,API,patchLiveScreen,true);},60000);
setInterval(()=>{if(snap&&org&&!document.hidden){if(page==='dashboard')updateDashboardClock();updateStaffClock()}},1000);

setInterval(()=>{if(snap&&org&&page==='profile'&&!dialog.open&&!serviceDialog.open&&!document.hidden)ensureProfilePhotos(state,API,renderApp)},60000);

window.matchMedia?.('(max-width:760px) and (pointer:coarse)')?.addEventListener?.('change',()=>{if(snap&&org&&['dashboard','profile','attendance','roster'].includes(page)&&!dialog.open)renderApp();});
