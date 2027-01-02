// Local parsing only. Neither workbook bytes nor PDF bytes leave the browser.
import {csv} from './ui.js';
import {parseRosterCsv,rosterTemplateTitle,detectRosterTitle} from './roster-import-logic.js';
const norm=s=>String(s||'').toLowerCase().replace(/[^a-z0-9]/g,'');
const ids=new Set(['empid','empcode','employeeid','employeecode','staffid','staffcode','code']);
const hasHeader=rows=>rows.some(r=>r.some(x=>ids.has(norm(x))));
const byteLimit=12_000_000;
const xml=s=>{const doc=new DOMParser().parseFromString(s,'application/xml');if(doc.querySelector('parsererror')||doc.doctype)throw Error('Invalid workbook XML');return doc;};
const tags=(node,name)=>Array.from(node.getElementsByTagNameNS('*',name));
const txt=node=>tags(node,'t').map(n=>n.textContent).join('');
const safePath=p=>p&&!p.includes('..')&&!p.startsWith('/')&&!p.includes('\\');
async function unzipWorkbook(file){
 const bytes=new Uint8Array(await file.arrayBuffer());if(bytes.length>byteLimit||bytes.length<22)throw Error('Choose an Excel .xlsx file below 12 MB');const v=new DataView(bytes.buffer);
 let end=-1;for(let i=bytes.length-22;i>=Math.max(0,bytes.length-65557);i--)if(v.getUint32(i,true)===0x06054b50){end=i;break;}
 if(end<0||v.getUint16(end+4,true)||v.getUint16(end+6,true))throw Error('Invalid or multi-volume Excel workbook');
 let n=v.getUint16(end+10,true),at=v.getUint32(end+16,true),total=0;const map=new Map(),dec=new TextDecoder();
 if(n>300||at>=end)throw Error('Excel workbook is too complex');
 for(let i=0;i<n;i++){
  if(at+46>end||v.getUint32(at,true)!==0x02014b50)throw Error('Invalid ZIP directory');
  const flag=v.getUint16(at+8,true),method=v.getUint16(at+10,true),packed=v.getUint32(at+20,true),size=v.getUint32(at+24,true),nl=v.getUint16(at+28,true),xl=v.getUint16(at+30,true),cl=v.getUint16(at+32,true),off=v.getUint32(at+42,true),name=dec.decode(bytes.slice(at+46,at+46+nl));at+=46+nl+xl+cl;total+=size;
  if(total>32_000_000||size>8_000_000||flag&1||![0,8].includes(method)||!safePath(name))throw Error('Unsupported or oversized workbook');
  if(off+30>bytes.length||v.getUint32(off,true)!==0x04034b50)throw Error('Invalid ZIP entry');const start=off+30+v.getUint16(off+26,true)+v.getUint16(off+28,true);
  if(start+packed>bytes.length||map.has(name))throw Error('Invalid ZIP entry');map.set(name,{method,start,packed,size});
 }
 return async name=>{const x=map.get(name);if(!x)return '';let raw=bytes.slice(x.start,x.start+x.packed);if(x.method===8){if(!globalThis.DecompressionStream)throw Error('This browser cannot open compressed Excel; use CSV');const reader=new Blob([raw]).stream().pipeThrough(new DecompressionStream('deflate-raw')).getReader();let parts=[],sum=0;try{for(;;){const {done,value}=await reader.read();if(done)break;sum+=value.length;if(sum>x.size||sum>8_000_000)throw Error('Workbook expands beyond safe limits');parts.push(value);}}finally{await reader.cancel();}raw=new Uint8Array(await new Blob(parts).arrayBuffer());}if(raw.length!==x.size)throw Error('Invalid workbook size');return dec.decode(raw);};
}
function column(ref){const m=String(ref||'').match(/^([A-Z]+)[0-9]+$/);if(!m)return -1;let i=0;for(const ch of m[1])i=i*26+ch.charCodeAt(0)-64;return i-1;}
export async function readExcelRoster(file){
 const get=await unzipWorkbook(file),work=xml(await get('xl/workbook.xml')),rels=xml(await get('xl/_rels/workbook.xml.rels'));
 const relMap=new Map(tags(rels,'Relationship').map(r=>[r.getAttribute('Id'),r.getAttribute('Target')]));
 const sharedText=await get('xl/sharedStrings.xml'),shared=sharedText?tags(xml(sharedText),'si').map(txt):[];
 const matches=[];
 const sheets=tags(work,'sheet');if(sheets.length>12)throw Error('Save the roster sheet as its own Excel file');
 for(const sheet of sheets){if(sheet.getAttribute('state')==='hidden'||sheet.getAttribute('state')==='veryHidden')continue;const rel=relMap.get(sheet.getAttribute('r:id'));const path=rel?.startsWith('/xl/')?rel.slice(1):'xl/'+rel;if(!safePath(path)||!/^xl\/worksheets\/[^/]+\.xml$/.test(path))continue;
  const source=await get(path);if(!source)continue;const doc=xml(source),rows=[];
  for(const r of tags(doc,'row')){let values=[],next=0;for(const c of tags(r,'c')){let index=column(c.getAttribute('r'));if(index<0)index=next;next=index+1;if(index>=500)continue;const type=c.getAttribute('t'),v=tags(c,'v')[0]?.textContent||'';values[index]=type==='s'?(shared[Number(v)]??''):type==='inlineStr'?txt(c):type==='e'?'?':v;}if(values.some(x=>String(x||'').trim()))rows.push(Array.from(values,x=>x??''));if(rows.length>500)throw Error('Save one roster sheet with at most 500 rows');}
  if(hasHeader(rows))matches.push(rows);
 }
 if(matches.length!==1)throw Error(matches.length?'Workbook has multiple roster sheets; save one sheet separately':'Excel sheet needs an Emp ID column and day headers');
 return csv(matches[0]);
}
// A conservative positioned text reader. Scanned, ambiguous or merged tables
// fall back to visible PDF-page alignment and manual/OCR review, never guessed.
function linesFor(items){const lines=[];for(const i of items.filter(x=>typeof x.str==='string'&&x.str.trim()&&Array.isArray(x.transform)).sort((a,b)=>b.transform[5]-a.transform[5]||a.transform[4]-b.transform[4])){const y=i.transform[5],x=i.transform[4],line=lines.find(l=>Math.abs(l.y-y)<=2.5);const token={text:i.str.trim(),x,w:i.width||0};if(line)line.tokens.push(token);else lines.push({y,tokens:[token]});}for(const l of lines)l.tokens.sort((a,b)=>a.x-b.x);return lines;}
const dayNum=(v,month)=>{const x=String(v).trim(),d=x.match(/^(\d{1,2})[-/](\d{1,2})[-/](\d{2}|\d{4})$/);if(d){const y=d[3].length===2?'20'+d[3]:d[3];return y+'-'+String(+d[2]).padStart(2,'0')===month?+d[1]:0;}return /^\d{1,2}$/.test(x)?+x:0;};
export function pdfTableRows(items,scope){
 const lines=linesFor(items),idx=lines.findIndex(l=>l.tokens.some(t=>ids.has(norm(t.text)))&&l.tokens.some(t=>dayNum(t.text,scope.month)>0));if(idx<0)return null;
 const headers=lines[idx].tokens.filter(t=>t.text),days=headers.map((t,i)=>({day:dayNum(t.text,scope.month),i})).filter(t=>t.day>=1&&t.day<=31);
 if(!days.length||new Set(days.map(x=>x.day)).size!==days.length||days.some(x=>x.day<Number(scope.from.slice(-2))||x.day>Number(scope.to.slice(-2))))return null;
 const idIndex=headers.findIndex(t=>ids.has(norm(t.text))),pIndex=headers.findIndex(t=>['place','dutyplace','ward','location'].includes(norm(t.text)));if(idIndex<0||idIndex>=days[0].i)return null;
 const rows=[['Name','Emp ID','Place',...days.map(x=>x.day)]];
 for(const l of lines.slice(idx+1)){const values=headers.map(()=>[]);for(const t of l.tokens){const minX=headers[0].x-8;if(t.x<minX)continue;let col=0;for(let i=1;i<headers.length;i++){if(t.x>=headers[i].x-4)col=i;else break;}values[col].push(t.text);}
 const code=values[idIndex].join(' ').trim();if(!/^[A-Za-z0-9_-]{1,60}$/.test(code)){if(days.some(x=>/^(M|E|N|G|WO|[MEN]\+[MEN])$/i.test(values[x.i].join(' ').trim())))return null;continue;}
 rows.push([idIndex?values[0].join(' '):'',code,pIndex>=0?values[pIndex].join(' '):'',...days.map(x=>values[x.i].join(' '))]);
 if(rows.length>101)throw Error('PDF page has over 100 employee rows');
 }
 return rows.length>1?rows:null;
}
export async function readPdfRoster(file,scope,pageNo=1){
 if(file.size>15_000_000)throw Error('PDF must be under 15 MB');const lib=await import('./vendor/pdf-4.10.38.min.mjs');lib.GlobalWorkerOptions.workerSrc=new URL('./vendor/pdf-worker-4.10.38.min.mjs',import.meta.url).href;
 const task=lib.getDocument({data:await file.arrayBuffer(),isEvalSupported:false,disableFontFace:true,useSystemFonts:true,stopAtErrors:true,maxImageSize:20_000_000,verbosity:0});
 try{const doc=await task.promise;if(!Number.isInteger(pageNo)||pageNo<1||pageNo>doc.numPages||doc.numPages>100)throw Error('Choose a valid PDF page (up to 100 pages)');
  const page=await doc.getPage(pageNo),text=await page.getTextContent(),lines=linesFor(text.items),hint=detectRosterTitle(lines.map(l=>l.tokens.map(t=>t.text)));
  const parsed=pdfTableRows(text.items,scope);
  if(parsed&&(!hint.month||hint.month===scope.month))return {csv:csv([[rosterTemplateTitle(scope.month)],...parsed]),pages:doc.numPages,monthVerified:hint.month===scope.month};
  const base=page.getViewport({scale:1}),scale=Math.min(3,2800/Math.max(base.width,base.height)),vp=page.getViewport({scale}),canvas=document.createElement('canvas');canvas.width=Math.ceil(vp.width);canvas.height=Math.ceil(vp.height);
  await page.render({canvasContext:canvas.getContext('2d'),viewport:vp}).promise;return {canvas,pages:doc.numPages,monthVerified:hint.month===scope.month,hint:hint.month};
 }finally{await task.destroy();}
}
