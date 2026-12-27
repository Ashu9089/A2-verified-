import {URL as API_URL,KEY} from './config.js';
import {renderIdCard,paintIdCardQR,cardTokenFromHash,cardShareUrl} from './id-card-render.js';
const target=document.querySelector('#id-card-public');
function unavailable(message='This ID card link is unavailable, expired or revoked.'){
 target.textContent='';const box=document.createElement('div');box.className='idc-public-error';const h=document.createElement('h2');h.textContent='ID card unavailable';const p=document.createElement('p');p.textContent=message;box.append(h,p);target.append(box);
}
let sequence=0;
async function load(){
 const current=++sequence;target.textContent='Opening identity card securely…';
 const token=cardTokenFromHash(location.hash);
 if(!token){unavailable();return;}
 try{
  // This standalone page never reads the logged-in application's session.
  const result=await fetch(API_URL+'/rest/v1/rpc/inlist_v2_id_card_public',{method:'POST',headers:{apikey:KEY,'Content-Type':'application/json'},body:JSON.stringify({p_token:token}),credentials:'omit',cache:'no-store',referrerPolicy:'no-referrer'});
  if(current!==sequence)return;
  if(!result.ok){unavailable();return;}
  const card=await result.json();if(current!==sequence)return;if(!card||!card.active){unavailable();return;}
  target.innerHTML=renderIdCard(card,cardShareUrl(token),true);
  paintIdCardQR(target,cardShareUrl(token));
 }catch{if(current===sequence)unavailable('Connect to the internet and reopen the shared link.');}
}
window.addEventListener('hashchange',load);window.addEventListener('pageshow',e=>{if(e.persisted)load();});load();
