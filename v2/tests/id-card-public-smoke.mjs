import assert from 'node:assert/strict';
const token='ab'.repeat(32);let fetches=[];
const target={innerHTML:'',textContent:'',querySelector(){return null},append(){}};globalThis.document={querySelector:()=>target,createElement:()=>({append(){},textContent:''})};
globalThis.location={hash:'#'+token};const events={};globalThis.window={addEventListener:(e,h)=>{events[e]=h}};
globalThis.fetch=async(url,opt)=>{fetches.push({url,opt});return new Response(JSON.stringify({company:'QA Hospital',name:'Public Example',employee_code:'QA001',role:'employee',designation:'Nurse',active:true}),{status:200})};
await import('../id-card-public.js?smoke=valid');for(let i=0;i<10;i++)await new Promise(r=>setImmediate(r));
assert.equal(fetches.length,1);assert(fetches[0].url.endsWith('/rpc/inlist_v2_id_card_public'));assert.deepEqual(JSON.parse(fetches[0].opt.body),{p_token:token});assert.equal(fetches[0].opt.credentials,'omit');assert.equal(fetches[0].opt.headers.Authorization,undefined);assert.match(target.innerHTML,/Public Example/);assert.doesNotMatch(target.innerHTML,/dashboard|Download/i);
globalThis.location.hash='#QA001';events.hashchange();for(let i=0;i<3;i++)await new Promise(r=>setImmediate(r));assert.equal(fetches.length,1);
console.log('PASS: standalone public card uses only the capability, no login/session or workforce API calls');
