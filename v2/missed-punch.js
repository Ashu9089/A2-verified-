import * as U from './ui.js';
const {E,field,select,textarea,form,today,isodate,nextDay,dateOf}=U;
const localTime=stamp=>new Intl.DateTimeFormat('en-GB',{timeZone:'Asia/Kolkata',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).format(new Date(stamp));
export function correctionDefaults(row){
 const stamp=row?.suggested_at;
 return {direction:row?.direction||'',time:stamp?localTime(stamp):'',offset:stamp&&dateOf(stamp)!==row.date?'1':'0'};
}
export async function openMissedPunch(s,h,initial=''){
 const oid=s.org,actor=s.data.me.id,valid=()=>s.org===oid&&s.data.me.id===actor;
 const max=today(),min=dateOf(new Date(Date.now()-Math.max(0,Number(s.data.org.edit_days)||0)*86400000));
 const month=initial&&initial>=min&&initial<=max?initial.slice(0,7):max.slice(0,7);
 let rows=[],sequence=0,loaded=false;
 h.modal('Request missed punch',form(field('Month','miss_month','month',month,'required min="'+min.slice(0,7)+'" max="'+max.slice(0,7)+'"')+
 select('Duty date','start_date',[['','Loading dates…']],'','required')+
 '<div id="miss-punch-context" class="muted small" aria-live="polite"></div>'+
 select('Missing punch','direction',[['','Select IN or OUT'],['in','Punch IN'],['out','Punch OUT']],'','required')+
 select('Actual punch date','punch_day_offset',[['0','Same date'],['1','Next day (overnight)']],'0')+
 field('Actual punch time (IST)','time','time','','required')+textarea('Reason','reason','','required minlength="3" maxlength="1500"'),'Submit request'),async v=>{
  if(!loaded||!valid())throw Error('Load eligible dates first');
  const row=rows.find(r=>r.date===v.start_date);
  if(!row||!['in','out'].includes(v.direction)||!/^([01]\d|2[0-3]):[0-5]\d$/.test(v.time))throw Error('Select date, direction and actual time');
  if(row.direction&&row.direction!==v.direction)throw Error('Select the missing direction');
  const stamp=isodate(v.punch_day_offset==='1'?nextDay(row.date):row.date,v.time);
  await h.api.action('request_create',oid,{kind:'correction',start_date:row.date,end_date:row.date,direction:v.direction,punch_at:stamp,reason:v.reason});
 });
 const f=U.$('#modal-form'),m=f.querySelector('[name=miss_month]'),d=f.querySelector('[name=start_date]'),direction=f.querySelector('[name=direction]'),offset=f.querySelector('[name=punch_day_offset]'),time=f.querySelector('[name=time]'),context=f.querySelector('#miss-punch-context'),send=f.querySelector('[type=submit]');
 const choose=()=>{
  const row=rows.find(r=>r.date===d.value),v=correctionDefaults(row);
  direction.value=v.direction;offset.value=v.offset;time.value=v.time;
  direction.querySelector('[value=in]').disabled=!!row?.direction&&row.direction!=='in';direction.querySelector('[value=out]').disabled=!!row?.direction&&row.direction!=='out';
  context.textContent=row?[row.shift||row.label,...(row.punches||[]).map(p=>p.direction.toUpperCase()+' '+localTime(p.at))].join(' · '):'';
  send.disabled=!loaded||!row;for(const el of [direction,offset,time])el.disabled=!row;
 };
 const load=async preferred=>{
  const seq=++sequence;loaded=false;rows=[];d.innerHTML='<option value="">Loading dates…</option>';d.disabled=true;choose();
  try{const r=await h.api.action('missed_punch_choices',oid,{month:m.value});
   if(!valid()||!f.isConnected||seq!==sequence)return;
   rows=(r.rows||[]).filter(row=>Array.isArray(row.punches)&&row.punches.some(p=>p.direction==='in'||p.direction==='out'));loaded=true;d.innerHTML='<option value="">'+(rows.length?'Select duty date':'No eligible dates')+'</option>'+rows.map(x=>'<option value="'+E(x.date)+'">'+E(x.date+' · '+x.label)+'</option>').join('');
   d.disabled=!rows.length;d.value=rows.some(x=>x.date===preferred)?preferred:'';choose();
  }catch(e){if(seq!==sequence||!f.isConnected)return;d.innerHTML='<option value="">Unable to load dates</option>';context.textContent=e.message;send.disabled=true;}
 };
 d.addEventListener('change',choose);m.addEventListener('change',()=>load(''));await load(initial);
}
