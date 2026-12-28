import {URL as API_URL,KEY} from '../config.js';
import {E} from '../ui.js';
export const tokenFromHash=h=>/^#[a-f0-9]{16}$/.test(String(h||''))?String(h).slice(1):null;
export async function publicCareer(token,action,data={}){
 const response=await fetch(API_URL+'/rest/v1/rpc/inlist_v2_careers_public',{method:'POST',headers:{apikey:KEY,'Content-Type':'application/json'},body:JSON.stringify({p_token:token,p_action:action,p_data:data}),credentials:'omit',cache:'no-store',referrerPolicy:'no-referrer'});
 if(!response.ok){let data;try{data=await response.json()}catch{}const msg=data?.message||'';throw Error(/Vacancy unavailable|Application intake is busy|Enter valid name|Upload (valid )?PDF|Application not accepted/.test(msg)?msg:'Unable to open or submit the vacancy. Please try again.');}return response.json();
}
export async function cvBase64(file){
 if(!file||!file.size)return null;
 if(file.size>524288||file.type!=='application/pdf'&&!/\.pdf$/i.test(file.name||''))throw Error('Choose a PDF CV up to 512 KB.');
 const bytes=new Uint8Array(await file.arrayBuffer());
 if(bytes.length<10||String.fromCharCode(...bytes.slice(0,5))!=='%PDF-')throw Error('Choose a valid PDF CV.');
 let binary='';for(let i=0;i<bytes.length;i+=8192)binary+=String.fromCharCode(...bytes.subarray(i,i+8192));return btoa(binary);
}
export function jobHtml(j){
 return '<section class="jobs-card"><div class="jobs-label">Now hiring</div><h1>'+E(j.title)+'</h1><p class="jobs-copy"><strong>'+E(j.company)+'</strong></p><div class="jobs-meta">'+[j.department,j.branch||'All branches',j.openings+' position(s)','Apply by '+j.last_date].filter(Boolean).map(x=>'<span>'+E(x)+'</span>').join('')+'</div><h2>About the role</h2><p class="jobs-copy">'+E(j.description)+'</p>'+(j.qualification?'<h2>Requirements</h2><p class="jobs-copy">'+E(j.qualification)+'</p>':'')+'</section><section class="jobs-card"><h2>Apply for this vacancy</h2><p class="jobs-muted">No IN-LIST account is required. The hiring company will review your application. Submission is not a job offer or a promise of an interview.</p><form id="job-form" class="jobs-form"><label>Full name<input name="name" autocomplete="name" required minlength="2" maxlength="100"></label><label>Email address<input name="email" type="email" autocomplete="email" required maxlength="100"></label><label>Mobile number<input name="phone" type="tel" autocomplete="tel" required maxlength="21"></label><label>Qualification / relevant experience (optional)<textarea name="qualification" rows="3" maxlength="500"></textarea></label><label>CV PDF (optional, maximum 512 KB)<input type="file" name="cv" accept="application/pdf,.pdf"></label><label class="jobs-trap" aria-hidden="true">Leave blank<input name="website" tabindex="-1" autocomplete="off"></label><p class="jobs-muted">Your name, contact, experience and optional CV will be available to the hiring company Owner and authorized Master Developer for recruitment and stored in IN-LIST. Contact is not verified. Do not include Aadhaar, bank, patient data, passwords or OTPs. For correction or deletion, contact the hiring organization directly.</p><label class="jobs-consent"><input name="consent" type="checkbox" required><span>I consent to sharing my information for this vacancy.</span></label><p id="job-error" role="alert" class="jobs-alert"></p><button type="submit" class="jobs-submit">Submit application</button></form></section>';
}
let sequence=0;
export async function loadJob(target,hash,request=publicCareer){
 const current=++sequence,token=tokenFromHash(hash);
 if(!token){target.innerHTML='<section class="jobs-card"><h1>Vacancy link required</h1><p>Open the recruitment link shared by the hiring organization.</p></section>';return;}
 target.innerHTML='<section class="jobs-card">Opening vacancy…</section>';
 try{
  const job=await request(token,'get');if(sequence!==current)return;
  target.innerHTML=jobHtml(job);
  const form=target.querySelector('#job-form');
  form.onsubmit=async e=>{
   e.preventDefault();if(sequence!==current)return;
   const button=form.querySelector('button'),error=form.querySelector('#job-error'),fd=new FormData(form);button.disabled=true;error.textContent='';
   try{const cv=await cvBase64(fd.get('cv'));if(sequence!==current)return;
    const result=await request(token,'apply',{name:String(fd.get('name')||''),email:String(fd.get('email')||''),phone:String(fd.get('phone')||''),qualification:String(fd.get('qualification')||''),website:String(fd.get('website')||''),consent:fd.get('consent')==='on',cv_b64:cv});
    if(sequence!==current)return;if(!result.accepted)throw Error('Application was not accepted. Please retry.');
    target.innerHTML='<section class="jobs-card jobs-success"><div class="jobs-label">Application received</div><h1>Thank you for applying</h1><p>We received your submission for '+E(job.title)+' at '+E(job.company)+'. If shortlisted, the hiring organization will contact you. You do not need to create an IN-LIST account yet.</p></section>';
   }catch(ex){if(sequence===current)error.textContent=ex.message||'Please retry.';}finally{button.disabled=false;}
  };
 }catch{if(sequence===current)target.innerHTML='<section class="jobs-card"><h1>Vacancy unavailable</h1><p>The link may be closed, expired or temporarily unavailable. Contact the hiring company.</p></section>';}
}
if(globalThis.document&&globalThis.location){const target=document.querySelector('#job');if(target){const load=()=>loadJob(target,location.hash);window.addEventListener('hashchange',load);window.addEventListener('pageshow',e=>{if(e.persisted)load();});load();}}
