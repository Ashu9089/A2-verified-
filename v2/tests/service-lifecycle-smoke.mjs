import assert from 'node:assert/strict';
const mode=process.argv[2]||'active';
const linkId='b58b99ea-0d3f-45c2-8f6a-a1c2bfadc21b';const linked={id:linkId,title:'Synthetic Leave Approved',body:'OL approved by QA Owner <example> & manager',created_at:'2026-12-27T09:30:00Z',read_at:null};
const orgId='qa-company',member={id:'qa-member',name:'Synthetic Employee',email:'qa@example.invalid',employee_code:'QA1',role:'employee',enabled:true,branch_id:'b'};
const fakeSession={access_token:'synthetic-access',refresh_token:'synthetic-refresh',expires_at:Math.floor(Date.now()/1000)+3600};
const context={email:member.email,developer:false,developer_master:false,memberships:[{org_id:orgId,organization:'Synthetic Company',code:'IN-QA',role:'employee'}],invitations:[],can_create_org:false};
const snap={me:member,org:{id:orgId,name:'Synthetic Company',code:'IN-QA',features:['attendance','notifications','roster','profile'],calendar_features:['attendance','roster'],employee_calendar_features:['attendance','roster'],role_permissions:{},plan:'free'},members:[member],branches:[],punches:[],rosters:[],requests:[],records:[],notifications:[],threads:[],notification_unread:0,own_punch_state:null,live_locations:[],qr_tokens:[]};
const maintenance={message:'Synthetic maintenance',starts_at:'2026-12-26T06:00:00Z',ends_at:'2026-12-26T08:00:00Z'};
const announcement={message:'Synthetic company notice',tone:'important',starts_at:maintenance.starts_at,ends_at:maintenance.ends_at};
let maintained=mode==='login-maintenance',notice=true;
const listeners={},docListeners={},timers=[],calls=[];
function node(){return {innerHTML:'',open:false,style:{},classList:{toggle(){},remove(){}},showModal(){this.open=true},close(){this.open=false},addEventListener(){},querySelector(){return null},querySelectorAll(){return []},matches(){return false}}}
const app=node(),dialog=node(),service=node(),authForm=node(),toast=node(),banner=node();
const doc={hidden:false,activeElement:null,querySelector:s=>({'#app':app,'#dialog':dialog,'#service-overlay':service,'#auth-form':authForm,'#toast':toast,'#service-announcement':banner}[s]||null),querySelectorAll:()=>[],addEventListener:(e,h)=>{(docListeners[e]??=[]).push(h)}};
globalThis.document=doc;globalThis.window={addEventListener:(e,h)=>{(listeners[e]??=[]).push(h)},dispatchEvent:e=>{for(const h of listeners[e.type]||[])h(e)},matchMedia:q=>({matches:mode==='staff-mobile'&&q.includes('pointer:coarse')}),scrollTo(){}};
Object.defineProperty(globalThis,'navigator',{value:{onLine:mode!=='offline',standalone:false},configurable:true});
globalThis.location={hash:'',protocol:'https:',pathname:'/v2/',search:mode.startsWith('email')?'?notification='+linkId:''};globalThis.history={replaceState(){}};
const cache=new Map();if(mode!=='offline')cache.set('inlist-v2-session:zfijctlfwdmtpftysore.supabase.co',JSON.stringify(fakeSession));
globalThis.sessionStorage={getItem:k=>cache.get(k)||null,setItem:(k,v)=>cache.set(k,v),removeItem:k=>cache.delete(k)};
globalThis.localStorage={getItem:()=>null,setItem(){},removeItem(){}};
globalThis.setInterval=(fn,ms)=>{timers.push({fn,ms});return timers.length};globalThis.clearInterval=()=>{};
globalThis.fetch=async(url,opts)=>{const name=url.split('/').at(-1);calls.push(name);const body=JSON.parse(opts.body||'{}');let data;
 if(name==='inlist_v2_context')data=context;
 else if(name==='inlist_v2_service_status')data=body.p_org?{maintenance:maintained?maintenance:null,announcement:notice?announcement:null}:{organizations:maintained?[{org_id:orgId,maintenance}]:[]};
 else if(name==='inlist_v2_snapshot')data=snap;
 else if(name==='inlist_v2_notification_link'){assert.equal(body.p_id,linkId);if(mode==='email-denied')return new Response(JSON.stringify({message:'Notification unavailable'}),{status:400});data={org_id:orgId,notification:linked};}
 else if(name==='inlist_v2_action'&&body.p_action==='notification_read'){assert.equal(body.p_org,orgId);assert.equal(body.p_data.id,linkId);data={unread:0,read_at:'2026-12-27T09:31:00Z'};}
 else throw Error('Unexpected request '+name);
 return new Response(JSON.stringify(data),{status:200});};
const flush=async()=>{for(let i=0;i<10;i++)await new Promise(r=>setImmediate(r));};
const fire=e=>{for(const h of listeners[e]||[])h({type:e})};
const click=async action=>{const b={dataset:{act:action},isConnected:true,disabled:false};const event={target:{closest:()=>b}};for(const h of docListeners.click||[])await h(event);await flush();};
await import('../app.js');await flush();
const poll=()=>timers.find(t=>t.ms===15000).fn();
if(mode==='offline'){
 assert(service.open);assert.match(service.innerHTML,/No internet connection/);assert.equal(calls.length,0);
 navigator.onLine=true;fire('online');await flush();assert(!service.open);assert.match(app.innerHTML,/Welcome back/);
 console.log('PASS: offline startup and reconnect to login without network requests while offline');
}else if(mode==='login-maintenance'){
 assert(service.open);assert.match(service.innerHTML,/Synthetic maintenance/);assert(!calls.includes('inlist_v2_snapshot'));
 maintained=false;poll();await flush();assert(!service.open);assert.equal(calls.at(-1),'inlist_v2_snapshot');assert.match(app.innerHTML,/Synthetic company notice/);
 console.log('PASS: logged-in picker maintenance block, automatic resume and announcement');
}else if(mode==='email-link'){
 assert(dialog.open);assert.match(dialog.innerHTML,/Synthetic Leave Approved/);assert.match(dialog.innerHTML,/&lt;example&gt; &amp; manager/);assert(calls.includes('inlist_v2_notification_link'));assert(calls.includes('inlist_v2_action'));console.log('PASS: authenticated older notification opens secure detail and marks read');
}else if(mode==='email-denied'){
 assert(!dialog.open);assert.match(app.innerHTML,/Choose your workspace/);assert(!calls.includes('inlist_v2_snapshot'));console.log('PASS: denied notification does not open workspace or expose detail');
}else if(mode==='staff-mobile'||mode==='staff-desktop'){
 await click('open-org:'+orgId);
 if(mode==='staff-mobile'){assert.match(app.innerHTML,/topbar staff-topbar/);assert.match(app.innerHTML,/mobile-bottom staff-bottom/);assert.match(app.innerHTML,/staff-home-main/);}
 else{assert.doesNotMatch(app.innerHTML,/topbar staff-topbar|mobile-bottom staff-bottom|staff-home-main/);assert.match(app.innerHTML,/staff-desktop-home/);assert.match(app.innerHTML,/class="mobile-bottom"/);}
 console.log('PASS: '+mode+' uses the intended mobile or classic desktop shell');
}else{
 assert.match(app.innerHTML,/Choose your workspace/);await click('open-org:'+orgId);assert.match(app.innerHTML,/Synthetic company notice/);
 maintained=true;poll();await flush();assert(service.open);assert.match(service.innerHTML,/Synthetic maintenance/);
 navigator.onLine=false;fire('offline');assert.match(service.innerHTML,/No internet connection/);
 navigator.onLine=true;fire('online');await flush();assert(service.open);assert.match(service.innerHTML,/Synthetic maintenance/);
 maintained=false;poll();await flush();assert(!service.open);assert.match(app.innerHTML,/Synthetic company notice/);
 notice=false;poll();await flush();assert.equal(banner.innerHTML,'');
 console.log('PASS: active session automatically blocked, offline priority, reconnect to maintenance, automatic resume, marquee expires');
}
