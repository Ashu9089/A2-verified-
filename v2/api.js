import {URL,KEY} from './config.js';
const storageKey='inlist-v2-session:'+new globalThis.URL(URL).hostname;
let session;
try{session=JSON.parse(sessionStorage.getItem(storageKey)||localStorage.getItem(storageKey)||'null')}catch{}
let remember=!!localStorage.getItem(storageKey);
export function saveSession(s, keep=remember){if(s&&s.expires_in&&!s.expires_at)s={...s,expires_at:Math.floor(Date.now()/1000)+Number(s.expires_in)};session=s;remember=keep;sessionStorage.removeItem(storageKey);localStorage.removeItem(storageKey);if(s)(keep?localStorage:sessionStorage).setItem(storageKey,JSON.stringify(s));}
export function currentSession(){return session}
async function call(path,{method='GET',body,token}={}){
 const headers={apikey:KEY,'Content-Type':'application/json',Authorization:'Bearer '+(token||KEY)};
 let res;try{res=await fetch(URL+path,{method,headers,body:body===undefined?undefined:JSON.stringify(body),...(path.endsWith('/inlist_v2_service_status')&&globalThis.AbortSignal?.timeout?{signal:AbortSignal.timeout(12000)}:{})});}catch(cause){const err=new Error(navigator.onLine===false?'No internet connection':'Unable to reach IN-LIST');err.network=true;window.dispatchEvent(new CustomEvent('inlist-network-error'));throw err;}

 const raw=await res.text();let data;try{data=JSON.parse(raw)}catch{data=raw}
 if(!res.ok){const err=new Error(data?.message||data?.msg||data?.error_description||data?.error||'Request failed ('+res.status+')');err.status=res.status;if(err.message==='INLIST_MAINTENANCE')window.dispatchEvent(new CustomEvent('inlist-maintenance'));throw err;}
 return data;
}
export async function auth(path,body,method='POST',token){return call('/auth/v1/'+path,{method,body,token})}
export async function signIn(email,password,keep){const s=await auth('token?grant_type=password',{email,password});saveSession(s,keep);return s;}
// Exact trusted application addresses; never derive a recovery target from an arbitrary host.
export function authRedirect(origin=globalThis.location?.origin){
 return origin==='https://app.in-list.in'?'https://app.in-list.in/':'https://ashu9089.github.io/A2-verified-/v2/';
}
function emailAuthPath(path){return path+'?redirect_to='+encodeURIComponent(authRedirect());}
export async function signUp(email,password){return auth(emailAuthPath('signup'),{email,password})}
export async function resend(email){return auth(emailAuthPath('resend'),{email,type:'signup'})}
export async function recover(email){return auth(emailAuthPath('recover'),{email})}
export async function verify(email,token,type){const s=await auth('verify',{email,token,type});if(s.access_token)saveSession(s);return s;}
let refreshing=null;
export async function refresh(){
 if(refreshing)return refreshing;
 if(!session?.refresh_token)throw new Error('Sign in again');
 const original=session;
 refreshing=(async()=>{try{const s=await auth('token?grant_type=refresh_token',{refresh_token:original.refresh_token});if(session===original)saveSession(s);else throw Error('Session changed');return s;}catch(e){if(session===original&&!e.network&&[400,401,403].includes(e.status))saveSession(null);throw e;}finally{refreshing=null}})();
 return refreshing;
}
export async function token(){if(!session?.access_token)throw new Error('Sign in required');const expiry=session.expires_at||0;if(expiry && expiry<Date.now()/1000+30)await refresh();return session.access_token}
export async function updatePassword(password){return auth('user',{password},'PUT',await token())}
export async function logout(){try{if(session)await auth('logout',undefined,'POST',await token())}catch{}finally{saveSession(null)}}
export async function rpc(name,body={}){return call('/rest/v1/rpc/inlist_v2_'+name,{method:'POST',body,token:await token()})}
export function context(){return rpc('context')}
export function snapshot(org){return rpc('snapshot',{p_org:org})}
export function action(name,org,data={}){return rpc('action',{p_action:name,p_org:org,p_data:data})}
export function consumeRedirect(){const h=new URLSearchParams(location.hash.slice(1));if(!h.get('access_token'))return null;const s={access_token:h.get('access_token'),refresh_token:h.get('refresh_token'),expires_at:Number(h.get('expires_at')||Math.floor(Date.now()/1000)+Number(h.get('expires_in')||3600))};saveSession(s);history.replaceState({},'',location.pathname+location.search);return h.get('type')}
