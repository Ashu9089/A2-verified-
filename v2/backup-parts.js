// Independently authenticated, encrypted parts of one complete consistent V6 snapshot.
// No passphrase, key or plaintext is kept in browser storage or sent to the API.
const enc=new TextEncoder(),dec=new TextDecoder('utf-8',{fatal:true});
const MAGIC=enc.encode('INLIST-BACKUP-PART-V1\n'),ITER=600000;
export const PART_SIZE=4*1024*1024,MAX_PARTS=30,MAX_BYTES=PART_SIZE*MAX_PARTS;
const hex=b=>Array.from(b,x=>x.toString(16).padStart(2,'0')).join('');
const unhex=s=>Uint8Array.from(s.match(/../g).map(x=>parseInt(x,16)));
const eq=(a,b)=>a.length===b.length&&a.every((v,i)=>v===b[i]);
const validHex=(s,n)=>typeof s==='string'&&s.length===n&&/^[0-9a-f]+$/.test(s);
const uuid=s=>typeof s==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(s);
export async function multipartKey(password,salt){
 if(!globalThis.crypto?.subtle)throw Error('Secure browser required (HTTPS)');
 const bytes=enc.encode(password);try{const base=await crypto.subtle.importKey('raw',bytes,'PBKDF2',false,['deriveKey']);return crypto.subtle.deriveKey({name:'PBKDF2',salt,iterations:ITER,hash:'SHA-256'},base,{name:'AES-GCM',length:256},false,['encrypt','decrypt']);}finally{bytes.fill(0);}
}
export function validateMultipartMeta(m){
 if(!uuid(m?.backup_id)||!Number.isInteger(m.total_bytes)||m.total_bytes<1||m.total_bytes>MAX_BYTES||!Number.isInteger(m.part_count)||m.part_count!==Math.ceil(m.total_bytes/PART_SIZE)||m.part_count>MAX_PARTS||!validHex(m.sha256,64)||m.part_size!==PART_SIZE)throw Error('Invalid multipart backup metadata');
 return m;
}
const expected=(m,i)=>Math.min(PART_SIZE,m.total_bytes-(i-1)*PART_SIZE);
export function decodePartPayload(result,m,index){
 validateMultipartMeta(m);
 if(result?.backup_id!==m.backup_id||result.index!==index||result.plain_bytes!==expected(m,index)||typeof result.payload!=='string'||result.payload.length!==4*Math.ceil(result.plain_bytes/3)||!/^[A-Za-z0-9+/]+={0,2}$/.test(result.payload))throw Error('Incomplete server backup part');
 const decoded=atob(result.payload),raw=new Uint8Array(decoded.length);for(let i=0;i<decoded.length;i++)raw[i]=decoded.charCodeAt(i);if(raw.length!==result.plain_bytes)throw Error('Incorrect backup part size');return raw;
}
export async function encryptMultipartPart(raw,m,index,key,salt){
 validateMultipartMeta(m);
 if(!Number.isInteger(index)||index<1||index>m.part_count||raw.length!==expected(m,index)||salt.length!==16)throw Error('Invalid part');
 const iv=crypto.getRandomValues(new Uint8Array(12));
 const meta={backup_id:m.backup_id,index,part_count:m.part_count,total_bytes:m.total_bytes,sha256:m.sha256,part_size:PART_SIZE,plain_bytes:raw.length,salt:hex(salt),iv:hex(iv)};
 const j=enc.encode(JSON.stringify(meta)),head=new Uint8Array(MAGIC.length+4+j.length);head.set(MAGIC);new DataView(head.buffer).setUint32(MAGIC.length,j.length);head.set(j,MAGIC.length+4);
 const cipher=await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData:head,tagLength:128},key,raw);
 // Verify every prepared file before handing it to the browser download manager.
 let round;try{round=new Uint8Array(await crypto.subtle.decrypt({name:'AES-GCM',iv,additionalData:head,tagLength:128},key,cipher));if(!eq(round,raw))throw Error('Backup part verification failed');}finally{round?.fill(0);}
 return new Blob([head,cipher],{type:'application/octet-stream'});
}
export async function readPartHeader(file){
 const prefix=new Uint8Array(await file.slice(0,MAGIC.length+4).arrayBuffer());if(prefix.length!==MAGIC.length+4||!eq(prefix.slice(0,MAGIC.length),MAGIC))throw Error('Unsupported backup part format');
 const len=new DataView(prefix.buffer).getUint32(MAGIC.length);if(len<2||len>2048)throw Error('Invalid backup part header');
 const head=new Uint8Array(await file.slice(0,MAGIC.length+4+len).arrayBuffer());if(head.length!==MAGIC.length+4+len)throw Error('Incomplete backup part header');
 let m;try{m=JSON.parse(dec.decode(head.slice(MAGIC.length+4)));}catch{throw Error('Invalid backup part header');}
 validateMultipartMeta(m);
 if(!Number.isInteger(m.index)||m.index<1||m.index>m.part_count||m.plain_bytes!==expected(m,m.index)||!validHex(m.salt,32)||!validHex(m.iv,24)||file.size!==head.length+m.plain_bytes+16)throw Error('Incomplete or invalid backup part');
 return {m,head,file};
}
export async function decryptMultipartSet(files,password){
 if(!files.length||files.length>MAX_PARTS)throw Error('Choose all encrypted backup parts');
 const headers=[];for(const f of files)headers.push(await readPartHeader(f));
 const first=headers[0].m,keys=['backup_id','part_count','total_bytes','sha256','part_size','salt'];
 if(headers.length!==first.part_count||headers.some(({m})=>keys.some(k=>m[k]!==first[k]))||new Set(headers.map(x=>x.m.index)).size!==first.part_count||new Set(headers.map(x=>x.m.iv)).size!==first.part_count)throw Error('Missing, duplicate or mixed backup parts. Select every part from the same export.');
 // Large restore previews are desktop work: downloads remain sequential and lightweight on phones.
 if(first.total_bytes>64*1024*1024&&globalThis.matchMedia?.('(max-width:760px) and (pointer:coarse)')?.matches)throw Error('Use a computer to verify this large multipart backup');
 const key=await multipartKey(password,unhex(first.salt)),all=new Uint8Array(first.total_bytes);
 try{
  for(const {m,head,file} of headers){
   let part;try{part=new Uint8Array(await crypto.subtle.decrypt({name:'AES-GCM',iv:unhex(m.iv),additionalData:head,tagLength:128},key,await file.slice(head.length).arrayBuffer()));if(part.length!==m.plain_bytes)throw Error('Invalid part length');all.set(part,(m.index-1)*PART_SIZE);}catch{throw Error('Incorrect backup passphrase or damaged part '+m.index);}finally{part?.fill(0);}
  }
  if(hex(new Uint8Array(await crypto.subtle.digest('SHA-256',all)))!==first.sha256)throw Error('Complete backup checksum mismatch');
  let data;try{data=JSON.parse(dec.decode(all));}catch{throw Error('Invalid reassembled archive');}
  if(data.backup_id!==first.backup_id)throw Error('Backup ID mismatch');
  return data;
 }finally{all.fill(0);}
}
