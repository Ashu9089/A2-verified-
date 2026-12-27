import assert from 'node:assert/strict';
globalThis.localStorage={getItem:()=>null,removeItem(){},setItem(){}}; globalThis.sessionStorage=globalThis.localStorage;
const oldSite = 'https://ashu9089.github.io/A2-verified-/v2/';
const newSite = 'https://app.in-list.in/';
const { authRedirect, signUp, resend, recover } = await import('../api.js');
let requests=[];
globalThis.fetch=async(url,opts)=>{requests.push([new URL(url),JSON.parse(opts.body)]);return {ok:true,text:async()=> '{}'};};
for(const [origin,site] of [['https://app.in-list.in',newSite],['https://ashu9089.github.io',oldSite],['https://untrusted.example',oldSite],['http://app.in-list.in',oldSite]]){
 globalThis.location={origin};
 assert.equal(authRedirect(),site);
 await signUp('test@example.invalid','not-a-real-password');
 await resend('test@example.invalid');
 await recover('test@example.invalid');
 for(const [endpoint,[url]] of ['signup','resend','recover'].map((endpoint,i)=>[endpoint,requests[i]])){
  assert.equal(url.pathname,'/auth/v1/'+endpoint);
  assert.equal(url.searchParams.get('redirect_to'),site);
 }
 requests=[];
}
console.log('Domain-aware signup, resend, recovery: exact allowlist and safe fallback passed (mock requests only).');
