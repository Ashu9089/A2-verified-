import assert from 'node:assert/strict';
const mode=process.argv[2]||'otp';
const cache=new Map(),local=new Map(),listeners={},docListeners={},timers=[],calls=[];
const key='inlist-v2-session:zfijctlfwdmtpftysore.supabase.co',recoveryKey=key+':recovery';
const future=Math.floor(Date.now()/1000)+3600;
const fake={access_token:'synthetic-recovery-token',refresh_token:'synthetic-refresh',expires_at:future};
const normal={access_token:'synthetic-password-token',refresh_token:'synthetic-normal-refresh',expires_at:future};
const storage=m=>({getItem:k=>m.get(k)||null,setItem:(k,v)=>m.set(k,v),removeItem:k=>m.delete(k)});
globalThis.sessionStorage=storage(cache);globalThis.localStorage=storage(local);
if(mode==='reload')cache.set(recoveryKey,JSON.stringify({access_token:fake.access_token,expires_at:future}));
if(mode==='reload')local.set(key,JSON.stringify(normal));
function node(){return {innerHTML:'',open:false,style:{},classList:{toggle(){},remove(){}},showModal(){this.open=true},close(){this.open=false},addEventListener(){},querySelector(){return null},querySelectorAll(){return []},matches(){return false}}}
const app=node(),dialog=node(),service=node(),form=node(),toast=node(),button={disabled:false};
form.querySelector=()=>button;
globalThis.FormData=class{constructor(f){return Object.entries(f.fields||{})}};
globalThis.document={hidden:false,activeElement:null,querySelector:s=>({'#app':app,'#dialog':dialog,'#service-overlay':service,'#auth-form':form,'#toast':toast}[s]||null),querySelectorAll:()=>[],addEventListener:(e,h)=>{(docListeners[e]??=[]).push(h)}};
globalThis.window={addEventListener:(e,h)=>{(listeners[e]??=[]).push(h)},dispatchEvent:e=>{for(const h of listeners[e.type]||[])h(e)},matchMedia:()=>({matches:false}),scrollTo(){}};
Object.defineProperty(globalThis,'navigator',{value:{onLine:true,standalone:false},configurable:true});
globalThis.location={hash:mode==='link'?'#type=recovery&access_token='+fake.access_token+'&refresh_token='+fake.refresh_token+'&expires_at='+future:'',protocol:'https:',origin:'https://app.in-list.in',pathname:'/',search:''};
globalThis.history={replaceState(){location.hash=''}};
globalThis.setInterval=(fn,ms)=>{timers.push({fn,ms});return timers.length};globalThis.clearInterval=()=>{};globalThis.setTimeout=()=>0;globalThis.clearTimeout=()=>{};
let updated=false,rejectUpdate=false;
globalThis.fetch=async(url,opts)=>{
 const name=new URL(url).pathname.split('/').at(-1),body=JSON.parse(opts.body||'{}');calls.push({name,body,authorization:opts.headers.Authorization,url});
 let data={};let status=200;
 if(name==='verify'){assert.equal(body.type,'recovery');data=fake;}
 else if(name==='recover'){}
 else if(name==='user'){assert.equal(opts.headers.Authorization,'Bearer '+fake.access_token);assert.equal(opts.method,'PUT');if(rejectUpdate){status=400;data={message:'Synthetic rejected password'};}else{assert.equal(body.password,'New-test-password');updated=true;}}
 else if(name==='logout'){assert.equal(opts.headers.Authorization,'Bearer '+fake.access_token);if(!updated)assert.match(url,/scope=local/);}
 else if(name==='token'){assert.equal(body.email,'qa@example.invalid');if(!updated||body.password!=='New-test-password'){status=400;data={message:'Invalid login credentials'};}else data=normal;}
 else if(name==='inlist_v2_context'){assert.equal(opts.headers.Authorization,'Bearer '+normal.access_token);data={email:'qa@example.invalid',memberships:[],invitations:[],developer:false};}
 else if(name==='inlist_v2_service_status')data={organizations:[]};
 else throw Error('Unexpected request '+name);
 return new Response(JSON.stringify(data),{status});
};
const flush=async()=>{for(let i=0;i<12;i++)await new Promise(r=>setImmediate(r));};
const fire=e=>{for(const h of listeners[e]||[])h({type:e})};
const click=async act=>{const b={dataset:{act},isConnected:true,disabled:false};for(const h of docListeners.click||[])await h({target:{closest:()=>b}});await flush();};
const submit=async fields=>{form.fields=fields;await form.onsubmit({preventDefault(){},target:form});await flush();};
await import('../app.js');const api=await import('../api.js');await flush();
if(mode==='otp'||mode==='cancel'){assert.match(app.innerHTML,/Welcome back/);await click('auth-forgot');await submit({email:'qa@example.invalid'});assert.match(app.innerHTML,/Enter recovery code/);await submit({code:'123456'});}
assert.match(app.innerHTML,/Create new password/);assert(api.recoveryPending());assert.equal(api.currentSession(),null);
assert.equal(cache.get(key),undefined);assert.equal(local.get(key),undefined);assert.equal(JSON.parse(cache.get(recoveryKey)).refresh_token,undefined);
await assert.rejects(api.context(),/Complete password recovery/);
timers.find(x=>x.ms===15000).fn();fire('offline');fire('online');await flush();
assert.match(app.innerHTML,/Create new password/);assert(!calls.some(x=>x.name==='inlist_v2_context'));
if(mode==='cancel'){await click('auth-login');assert.match(app.innerHTML,/Welcome back/);assert(!api.recoveryPending());assert(!cache.get(recoveryKey));assert(calls.some(x=>x.name==='logout'));assert(!updated);console.log('PASS cancel recovery');}
else{
 rejectUpdate=true;await submit({password:'New-test-password',confirm:'New-test-password'});assert.match(app.innerHTML,/Create new password/);assert(!updated);assert(api.recoveryPending());assert.match(toast.textContent,/Synthetic rejected password/);
 rejectUpdate=false;await submit({password:'New-test-password',confirm:'New-test-password'});assert(updated);assert.match(app.innerHTML,/Welcome back/);assert(!api.recoveryPending());assert(!cache.get(recoveryKey));assert.equal(api.currentSession(),null);
 assert(!calls.some(x=>x.name==='inlist_v2_context'));
 await submit({email:'qa@example.invalid',password:'Old-test-password',remember:true});assert.match(app.innerHTML,/Welcome back/);assert.match(toast.textContent,/Invalid login credentials/);
 await submit({email:'qa@example.invalid',password:'New-test-password',remember:true});assert.match(app.innerHTML,/Choose your workspace/);assert(api.currentSession());assert(calls.some(x=>x.name==='inlist_v2_context'));
 console.log('PASS '+mode+' recovery: no auto-login, rejected update stays pending, new password login required (mock Auth).');
}
