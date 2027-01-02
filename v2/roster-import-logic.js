import {nextDay,isodate} from './ui.js';
export const DEFAULT_TIMES={M:['08:00','14:00'],E:['14:00','20:00'],N:['20:00','08:00'],G:['10:00','19:00']};
export const SHIFT_NAMES={M:['morning','Morning'],E:['evening','Evening'],N:['night','Night'],G:['general','General Shift']};
export const CODE_OPTIONS=[['','Blank / skip'],['?','Unclear / fix'],['M','M · Morning'],['E','E · Evening'],['N','N · Night'],['G','G · General'],['WO','WO · Weekly Off'],['M+E','M+E · Double'],['E+N','E+N · Double'],['M+N','M+N · Double']];
export function normalizeShift(value){
 const v=String(value??'').trim().toUpperCase().replace(/\s+/g,'');
 if(!v)return '';
 const alias={MORNING:'M',EVENING:'E',NIGHT:'N',GENERAL:'G',GENERALSHIFT:'G','W/O':'WO','W.O.':'WO',OFF:'WO',WEEKLYOFF:'WO'};
 const c=alias[v]||v.replaceAll('/','+');
 return ['M','E','N','G','WO','M+E','E+N','M+N'].includes(c)?c:'?';
}
export function parseCsv(input){
 let rows=[],row=[],v='',quote=false;input=String(input).replace(/^\uFEFF/,'');
 const first=input.split(/\r?\n/).find(x=>x.includes(',')||x.includes('\t')||x.includes(';'))||'';
 const sep=first.includes('\t')&&!first.includes(',')?'\t':first.includes(';')&&!first.includes(',')?';':',';
 for(let i=0;i<input.length;i++){const c=input[i];if(quote){if(c==='"'){if(input[i+1]==='"'){v+='"';i++;}else quote=false;}else v+=c;}else if(c==='"')quote=true;else if(c===sep){row.push(v);v='';}else if(c==='\n'){row.push(v.replace(/\r$/,''));if(row.some(x=>x.trim()))rows.push(row);row=[];v='';}else v+=c;}
 if(quote)throw Error('CSV has an unclosed quote');if(v||row.length){row.push(v.replace(/\r$/,''));if(row.some(x=>x.trim()))rows.push(row);}
 return rows;
}
const key=x=>String(x||'').trim().toLowerCase().replace(/[^a-z0-9]/g,'');
const idKeys=new Set(['employeeid','employeecode','empid','empcode','staffid','staffcode','code']);
const nameKeys=new Set(['staffname','employeename','name','staff']);
const placeKeys=new Set(['dutyplace','place','ward','workplace','location']);
const monthNames=['JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC'];
export function detectRosterTitle(lines){
 const ls=Array.isArray(lines)?lines.map(x=>Array.isArray(x)?x.filter(Boolean).join(' '):String(x)):String(lines).split(/\r?\n/);
 let month='',place='';
 for(let i=0;i<ls.length;i++){const line=ls[i].trim();const m=line.match(/\b(JAN(?:UARY)?|FEB(?:RUARY)?|MAR(?:CH)?|APR(?:IL)?|MAY|JUN(?:E)?|JUL(?:Y)?|AUG(?:UST)?|SEP(?:TEMBER)?|OCT(?:OBER)?|NOV(?:EMBER)?|DEC(?:EMBER)?)[\s\-–\/]*(20\d{2})\b/i);
  if(m&&/roster|duty/i.test(line)){month=m[2]+'-'+String(monthNames.indexOf(m[1].slice(0,3).toUpperCase())+1).padStart(2,'0');const prev=ls[i-1]?.trim()||'';if(prev.length>=3&&prev.length<=100&&/[A-Za-z]/.test(prev)&&!/(roster|date|employee|staff|excel|sheet)/i.test(prev))place=prev;}
 }
 return {month,place};
}
export function daysInMonth(month){if(!/^20\d{2}-(0[1-9]|1[0-2])$/.test(month))throw Error('Choose a valid roster month');const [y,m]=month.split('-').map(Number);return new Date(Date.UTC(y,m,0)).getUTCDate();}
const dateFor=(m,d)=>m+'-'+String(d).padStart(2,'0');
const cleanCode=v=>String(v??'').trim().toUpperCase();
export function rosterTemplateTitle(month){
 daysInMonth(month);const [year,m]=month.split('-').map(Number);const label=new Intl.DateTimeFormat('en-IN',{month:'long',year:'numeric',timeZone:'UTC'}).format(new Date(Date.UTC(year,m-1,1)));return 'DUTY ROSTER '+label.toUpperCase()+' ('+month+')';
}
export function rosterFilenameMonth(filename){const m=String(filename||'').match(/(?:^|[^A-Z])(?:IN-LIST-)?ROSTER[-_ ](20\d{2})[-_](0[1-9]|1[0-2])(?:[^0-9]|$)/i);return m?m[1]+'-'+m[2]:'';}
export function parseRosterCsv(text,month,defaultPlace='',filename=''){
 const max=daysInMonth(month),rows=parseCsv(text);if(!rows.length)throw Error('CSV is empty');
 const headerIndex=rows.findIndex(r=>r.some(v=>idKeys.has(key(v))));
 if(headerIndex<0)throw Error('CSV needs an EMP ID / employee_code column');
 const header=rows[headerIndex],keys=header.map(key),id=keys.findIndex(k=>idKeys.has(k)),nm=keys.findIndex(k=>nameKeys.has(k)),pl=keys.some(k=>placeKeys.has(k))?keys.findIndex(k=>placeKeys.has(k)):keys.indexOf('department');
 const hint=detectRosterTitle(rows.slice(0,headerIndex)),fileMonth=rosterFilenameMonth(filename);if(hint.month&&fileMonth&&hint.month!==fileMonth)throw Error('CSV heading and filename disagree. Download the correct month template.');if(hint.month&&hint.month!==month)throw Error('CSV heading says '+hint.month+'. Select that roster month first.');if(fileMonth&&fileMonth!==month)throw Error('CSV filename says '+fileMonth+'. Select that roster month first.');
 const place=defaultPlace.trim()||hint.place,groups=new Map();
 const dCol=keys.findIndex(k=>['date','workdate','dutydate'].includes(k)),sCol=keys.findIndex(k=>['shift','shiftcode','roster','duty'].includes(k));
 const group=(code,name,p)=>{const k=code+'|'+p,ex=groups.get(k);if(ex)return ex;const row={employee_code:code,name,place:p,cells:Array(max).fill(''),raw:Array(max).fill('')};groups.set(k,row);return row;};
 const put=(row,day,val)=>{if(row.raw[day-1]!==''&&String(val).trim()!==row.raw[day-1])throw Error('Duplicate roster cell for '+row.employee_code+' day '+day);row.raw[day-1]=String(val??'').trim();row.cells[day-1]=normalizeShift(val);};
 if(dCol>=0&&sCol>=0){
  for(const rr of rows.slice(headerIndex+1)){const code=cleanCode(rr[id]);if(!code)continue;const dt=String(rr[dCol]||'').trim(),m=dt.match(/^(20\d\d-\d\d)-(\d\d)$/);if(!m||m[1]!==month||+m[2]<1||+m[2]>max)throw Error('Date must be YYYY-MM-DD in selected month: '+dt);const g=group(code,String(rr[nm]||''),(rr[pl]||place).trim());put(g,+m[2],rr[sCol]);}
 }else{
  let h=header,skip=0;
  let dayCols=h.map((v,i)=>({i,n:/^\d{1,2}$/.test(String(v).trim())?Number(v):0})).filter(x=>x.n>0&&x.n<=max);
  // Hospital print layouts often use a weekday header, then a separate number row.
  if(dayCols.length===0&&rows[headerIndex+1]){h=rows[headerIndex+1];dayCols=h.map((v,i)=>({i,n:/^\d{1,2}$/.test(String(v).trim())?Number(v):0})).filter(x=>x.n>0&&x.n<=max);skip=1;}
  if(!dayCols.length||new Set(dayCols.map(x=>x.n)).size!==dayCols.length)throw Error('Use unique day-number headers 1–31 or long-format CSV');
  for(const rr of rows.slice(headerIndex+1+skip)){const code=cleanCode(rr[id]);if(!code)continue;const g=group(code,String(rr[nm]||''),(rr[pl]||place).trim());for(const c of dayCols)put(g,c.n,rr[c.i]);}
 }
 if(!groups.size)throw Error('No employee rows were found');if(groups.size>100)throw Error('Maximum 100 employee rows per import; split the CSV');
 return {rows:[...groups.values()],place,month,boundMonth:hint.month||fileMonth||(dCol>=0&&sCol>=0?month:'')};
}
export function photoRows(ids,values,month,start,place=''){
 const n=daysInMonth(month);return ids.map((id,i)=>({employee_code:cleanCode(id),name:'',place,cells:Array.from({length:n},(_,d)=>d+1>=start&&d+1<start+values[i].length?normalizeShift(values[i][d+1-start])||'?':''),raw:Array.from({length:n},(_,d)=>d+1>=start&&d+1<start+values[i].length?String(values[i][d+1-start]??'?'):'')}));
}
export function buildEntries(rows,month,times){
 const n=daysInMonth(month),entries=[],errors=[],seen=new Set();
 if(!rows.length)throw Error('No roster rows');
 for(const [ri,r] of rows.entries()){
  const code=cleanCode(r.employee_code),p=String(r.place||'').trim();
  for(let i=0;i<n;i++){
   const shift=r.cells[i];if(!shift)continue;const date=dateFor(month,i+1);const reason=(msg)=>errors.push({row:ri+1,date,error:msg});
   if(!code){reason('Enter employee ID');continue;}if(shift==='?'||normalizeShift(shift)==='?'){reason('Unclear shift code; choose correct shift or Blank / skip');continue;}if(shift!=='WO'&&!p){reason('Enter duty place');continue;}
   const key=code+'|'+date;if(seen.has(key)){reason('Duplicate employee/date');continue;}seen.add(key);
   const entry={employee_code:code,date,is_weekly_off:shift==='WO',shift_blocks:[],row:ri+1,code:shift};
   if(shift!=='WO'){
    let first=null,end=null;
    for(const c of shift.split('+')){
     const [start,finish]=times[c]||[];if(!/^([01]\d|2[0-3]):[0-5]\d$/.test(start||'')||!/^([01]\d|2[0-3]):[0-5]\d$/.test(finish||'')||start===finish){reason('Invalid '+c+' times');break;}
     let day=date,sa=isodate(day,start);if(first!==null&&Date.parse(sa)<first){day=nextDay(date);sa=isodate(day,start);}
     const ea=isodate(finish<start?nextDay(day):day,finish),st=Date.parse(sa),en=Date.parse(ea);first??=st;
     if((end!==null&&st<end)||en-first>86400000){reason('Double shifts overlap or exceed 24 hours');break;}
     end=en;const [type,name]=SHIFT_NAMES[c];entry.shift_blocks.push({type,name,place:p,start_at:sa,end_at:ea});
    }
    if(entry.shift_blocks.length!==shift.split('+').length)continue;
   }
   entries.push(entry);
  }
 }
 if(entries.length>3100)throw Error('Split imports larger than 3,100 duty dates.');
 return {entries,errors};
}
