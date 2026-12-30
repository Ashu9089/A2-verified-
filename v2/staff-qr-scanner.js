import * as U from './ui.js';
import {qrPunchEnabled,preflightQrPunch,submitQrPunch} from './geo-punch-policy.js';

export const useMobileQrScanner=()=>!!globalThis.matchMedia?.('(max-width:760px) and (pointer:coarse)')?.matches;
export const attendanceToken=value=>{const t=String(value||'').trim();return /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(t)?t:null;};

// Early client feedback only. The existing server action controls permission,
// branch, token expiry, punch direction, cooldown and the authoritative radius.
export function checkScanLocation(s,p){
 if(!Number.isFinite(p?.lat)||Math.abs(p.lat)>90||!Number.isFinite(p?.lng)||Math.abs(p.lng)>180||!Number.isFinite(p?.accuracy)||p.accuracy<0||p.accuracy>100)throw Error('Precise location unavailable. Turn on precise GPS and try again.');
 const branch=(s.data?.branches||[]).find(b=>b.id===s.data?.me?.branch_id);
 if(!branch||branch.lat==null||branch.lng==null||branch.radius_m==null||!Number.isFinite(+branch.lat)||!Number.isFinite(+branch.lng)||!Number.isFinite(+branch.radius_m)||+branch.radius_m<=0)throw Error('Your branch location is not configured. Contact your company.');
 const r=Math.PI/180,x=6371000*2*Math.asin(Math.sqrt(Math.min(1,Math.sin((p.lat-branch.lat)*r/2)**2+Math.cos(branch.lat*r)*Math.cos(p.lat*r)*Math.sin((p.lng-branch.lng)*r/2)**2)));
 if(x>branch.radius_m)throw Error('You are outside your assigned branch radius.');
 return p;
}

async function decodeWithLocalLibrary(video){
 await import('./vendor/jsqr-1.4.0.js');
 if(typeof globalThis.jsQR!=='function')throw Error('QR decoder unavailable');
 const canvas=document.createElement('canvas'),ctx=canvas.getContext('2d',{willReadFrequently:true});
 if(!ctx)throw Error('QR decoder unavailable');
 return async()=>{
  if(!video.videoWidth||!video.videoHeight)return [];
  const k=Math.min(1,640/Math.max(video.videoWidth,video.videoHeight));
  canvas.width=Math.max(1,Math.round(video.videoWidth*k));canvas.height=Math.max(1,Math.round(video.videoHeight*k));
  ctx.drawImage(video,0,0,canvas.width,canvas.height);
  const p=ctx.getImageData(0,0,canvas.width,canvas.height),qr=globalThis.jsQR(p.data,p.width,p.height,{inversionAttempts:'attemptBoth'});
  return qr?[{rawValue:qr.data}]:[];
 };
}
async function makeDecoder(video){
 if(globalThis.BarcodeDetector){
  try{
   const formats=await globalThis.BarcodeDetector.getSupportedFormats?.();
   if(!formats||formats.includes('qr_code')){
    const detector=new globalThis.BarcodeDetector({formats:['qr_code']});let fallback;
    return async()=>{if(fallback)return fallback();try{return await detector.detect(video);}catch{fallback=await decodeWithLocalLibrary(video);return fallback();}};
   }
  }catch{}
 }
 return decodeWithLocalLibrary(video);
}

export async function openAutoQrScanner(s,h,dep={}){
 if(!qrPunchEnabled(s))throw Error('QR punch redemption is disabled by Developer');
 const doc=dep.doc||document,acquire=dep.acquire||U.geo,media=dep.media||navigator.mediaDevices,decoder=dep.decoder||makeDecoder,notify=dep.toast||U.toast;
 const oid=s.org,actor=s.data.me.id,branch=s.data.me.branch_id;
 h.modal('Scan attendance QR','<section class="qr-auto-panel" id="qr-auto-panel"><p class="qr-auto-status" role="status" aria-live="polite">Checking your location…</p><p class="muted">Your location is used only for this punch. Scan the workplace QR to automatically record one IN or OUT.</p><div class="qr-auto-view" hidden><video playsinline muted autoplay aria-label="QR camera"></video><div class="qr-auto-frame" aria-hidden="true"></div></div><p class="muted qr-auto-hint" hidden>Hold the attendance QR inside the square.</p></section>');
 const dlg=doc.querySelector('#dialog'),panel=dlg?.querySelector('#qr-auto-panel'),status=panel?.querySelector('.qr-auto-status'),view=panel?.querySelector('.qr-auto-view'),video=view?.querySelector('video'),hint=panel?.querySelector('.qr-auto-hint');
 if(!panel||!video||!dlg.open)throw Error('Cannot open QR scanner');
 let stopped=false,submitting=false,stream,timer,deadline=0;
 const active=()=>!stopped&&dlg.open&&panel.isConnected&&s.org===oid&&s.data?.me?.id===actor&&s.data?.me?.branch_id===branch&&qrPunchEnabled(s)&&!doc.hidden;
 const releaseCamera=()=>{clearTimeout(timer);stream?.getTracks().forEach(t=>t.stop());stream=null;video.srcObject=null;view.hidden=true;hint.hidden=true;};
 const cleanup=()=>{if(stopped)return;stopped=true;releaseCamera();dlg.removeEventListener('close',cleanup);doc.removeEventListener('visibilitychange',visibility);globalThis.removeEventListener?.('pagehide',cleanup);};
 const fail=message=>{if(panel.isConnected&&dlg.open){panel.dataset.error='true';status.textContent=message;}cleanup();};
 const visibility=()=>{if(doc.hidden&&!submitting)fail('Scan cancelled. Reopen QR Scan when ready.');};
 dlg.addEventListener('close',cleanup,{once:true});doc.addEventListener('visibilitychange',visibility);globalThis.addEventListener?.('pagehide',cleanup,{once:true});
 try{
  const ctx=await preflightQrPunch(s,h);if(!active()){cleanup();return;}
  checkScanLocation(s,await acquire());if(!active()){cleanup();return;}
  status.textContent='Location verified. Opening camera…';
  if(!media?.getUserMedia)throw Error('Camera unavailable. Use a supported browser or enter the token on a computer.');
  const read=await decoder(video);if(!active()){cleanup();return;}
  const incoming=await media.getUserMedia({video:{facingMode:{ideal:'environment'}},audio:false});
  if(!active()){incoming.getTracks().forEach(t=>t.stop());cleanup();return;}
  stream=incoming;video.srcObject=stream;view.hidden=false;hint.hidden=false;await video.play();if(!active()){cleanup();return;}
  status.textContent='Scan your company QR';deadline=Date.now()+45000;
  const tick=async()=>{
   if(!active()){fail('QR scan cancelled or permission changed.');return;}
   if(Date.now()>deadline){fail('No QR scanned. Close and open QR Scan to try again.');return;}
   try{
    const found=await read();if(!active()){cleanup();return;}
    const token=(found||[]).map(v=>attendanceToken(v.rawValue)).find(Boolean);
    if(!token){if(found?.length)status.textContent='Use a valid IN-LIST attendance QR';timer=setTimeout(tick,250);return;}
    // Stop decoding before making the one mutation; never re-submit automatically.
    submitting=true;releaseCamera();status.textContent='QR detected. Recording attendance…';
    const result=await submitQrPunch(s,h,{token,consent:true},ctx,async()=>checkScanLocation(s,await acquire()),active);
    if(!result?.ok||!['in','out'].includes(result.direction)||result.source!=='qr')throw Error('Punch not confirmed. Check attendance before scanning again.');
    const sameWorkspace=s.org===oid&&s.data?.me?.id===actor;
    if(sameWorkspace){if(panel.isConnected&&dlg.open){status.textContent='Punch '+result.direction.toUpperCase()+' successful';dlg.close();}cleanup();notify('QR Punch '+result.direction.toUpperCase()+' successful');try{await h.reload();}catch{notify('Punch recorded. Refresh attendance to see the update.');}}
    else cleanup();
   }catch(e){fail(e?.message||'Scan failed. Check attendance before trying again.');}
  };
  timer=setTimeout(tick,0);
 }catch(e){fail(e?.message||'Unable to open camera or acquire location.');}
}
