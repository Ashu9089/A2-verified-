import * as U from './ui.js';
const {E,btn,select,form,table,card,fmt,pill}=U;
const rpc=(api,org,offset=0,quiet=360)=>api.rpc('biometric_health',{p_org:org||null,p_offset:offset,p_quiet_minutes:quiet});
export const healthAllowed=s=>s.org===null&&!!s.data&&(!s.data.regional||(s.data.regional_permissions||[]).includes('biometric_monitor'));
export function deviceFlags(r){
 const issues=[],notes=[];
 if(r.sync_state==='never_synced')issues.push('Never synced');
 if(r.sync_state==='sync_delayed')issues.push('Cloud sync delayed >5 min');
 if(r.queue_delayed)issues.push('Upload backlog >5 min');
 if(r.bridge_retry)issues.push('Bridge retry pending');
 if(r.upload_state==='quiet')notes.push('No recent device uploads');
 if(r.upload_state==='no_records')notes.push('No received punch records');
 if(r.unmatched>0)notes.push((r.unmatched>1000?'1000+':r.unmatched)+' records awaiting employee ID match');
 return {issues,notes};
}
function scope(s){
 if(!healthAllowed(s)||!['dashboard','organizations','controls','plans'].includes(s.page))return null;
 return s.page==='organizations'&&s.dataState?.companyDetail?.company?.id||'all';
}
const key=(s,where)=>String(s.ctx?.email||s.data?.regional_name||'developer')+':'+where;
export async function ensureBiometricHealth(s,api,render,force=false){
 const where=scope(s);if(!where)return;
 const k=key(s,where),old=s.dataState.biometricHealth;
 if(old?.key===k&&(old.loading||!force&&Date.now()-old.checked<60000))return;
 const cache={key:k,checked:Date.now(),loading:true,data:old?.key===k?old.data:null};s.dataState.biometricHealth=cache;
 try{const r=await rpc(api,where==='all'?null:where);if(s.dataState.biometricHealth!==cache||scope(s)!==where||key(s,where)!==k)return;cache.data=r;cache.error=null;}
 catch(e){if(s.dataState.biometricHealth===cache){cache.error=e.message;cache.data=null;}}
 finally{cache.loading=false;cache.checked=Date.now();}
 if(s.dataState.biometricHealth===cache&&scope(s)===where&&key(s,where)===k)render();
}
export function biometricHealthCard(s){
 if(!healthAllowed(s))return '';
 const where=scope(s);if(!where)return '';
 const h=s.dataState.biometricHealth?.key===key(s,where)?s.dataState.biometricHealth:null,rows=h?.data?.rows||[];
 const issues=rows.filter(x=>deviceFlags(x).issues.length).length,notes=rows.filter(x=>deviceFlags(x).notes.length).length,active=h?.data?.total;
 const content=h?.error?'<p class="notice warning">Health status unavailable. Open to retry.</p>':h?.data?'<div class="row wrap">'+pill(active+' active devices')+(issues?'<span class="pill red">'+E(issues)+' sync / queue alerts</span>':pill('No sync issue on this page'))+(notes?'<span class="pill amber">'+E(notes)+' upload / matching warnings</span>':'')+'</div><p class="muted small">Showing '+rows.length+' of '+active+' devices. Last checked '+E(fmt(h.data.checked_at))+' IST. Quiet device uploads are not proof a machine is offline.</p>':'<p class="muted">Checking authorized devices…</p>';
 return card('Biometric health alerts',content,'',btn('Open health center','bio-health:'+where,'primary'));
}
const cap=n=>n>1000?'1000+':String(n??0);
function detail(st){
 const r=st.data;if(!r)return '<p class="muted">Loading health…</p>';
 return '<div class="notice">Cloud sync success may be a heartbeat with zero new records. Device upload, latest actual punch and unmatched IDs are separate. A quiet machine can be idle; check the source PC or attendance software. No employee names, credentials or message alerts are shown. Deliberately disabled mappings are excluded.</div>'+
 '<p>'+E(r.total)+' active device(s) · '+E(fmt(r.checked_at))+' IST · alerts: sync / queue delayed over 5 min; upload quiet after '+E(r.quiet_minutes)+' min.</p>'+
 table(['Company / branch','Device','Status','Last cloud sync','Last device upload / received','Latest machine punch','Pending records'],r.rows.map(x=>{
  const a=deviceFlags(x);return [E(x.company)+'<br><small>'+E(x.code+' · '+x.branch)+'</small>',E(x.device_id),a.issues.length?'<span class="pill red">Attention</span><br>'+a.issues.map(E).join('<br>')+(a.notes.length?'<br>'+a.notes.map(E).join('<br>'):''):a.notes.length?'<span class="pill amber">Review</span><br>'+a.notes.map(E).join('<br>'):pill('Recent sync'),E(fmt(x.last_sync)),E(fmt(x.last_upload))+'<br><small>'+E(x.local_source?'Connector upload':'Mapped receiver')+'</small>',E(fmt(x.last_punch)),E(cap(x.raw_pending))+' pending upload<br>'+E(cap(x.unmatched))+' unmatched ID'];}),'No authorized active device mappings.')+
 '<div class="row">'+(st.offset>0?btn('Previous','bio-health-prev'):'')+(r.next_offset!=null?btn('Next 50','bio-health-next'):'')+'</div>';
}
async function load(s,h,st){if(!healthAllowed(s)||s.dataState.bioHealthModal!==st)return;const r=await rpc(h.api,st.org,st.offset,st.quiet);if(!healthAllowed(s)||s.dataState.bioHealthModal!==st)return;st.data=r;const el=U.$('#bio-health-result');if(el)el.innerHTML=detail(st);}
export async function biometricHealthAction(act,s,h){
 const [cmd,id]=act.split(':');if(!['bio-health','bio-health-prev','bio-health-next'].includes(cmd))return false;
 if(!healthAllowed(s))throw Error('Developer biometric monitoring required');
 if(cmd==='bio-health'){
  const st={org:!id||id==='all'?null:id,offset:0,quiet:360,data:null};s.dataState.bioHealthModal=st;
  h.modal('Developer · Biometric health',form(select('Warn when no new uploads for','quiet',[[15,'15 minutes'],[30,'30 minutes'],[60,'1 hour'],[180,'3 hours'],[360,'6 hours'],[720,'12 hours'],[1440,'24 hours']],st.quiet)+'<div id="bio-health-result">'+detail(st)+'</div>','Refresh health'),async v=>{st.quiet=Number(v.quiet);st.offset=0;await load(s,h,st);return false;});await load(s,h,st);return true;
 }
 const st=s.dataState.bioHealthModal;if(!st)throw Error('Open health center first');
 if(cmd==='bio-health-prev')st.offset=Math.max(0,st.offset-50);else if(st.data?.next_offset!=null)st.offset=st.data.next_offset;else return true;
 await load(s,h,st);return true;
}
