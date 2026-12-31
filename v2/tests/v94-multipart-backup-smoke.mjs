import assert from 'node:assert/strict';
import {writeFile,mkdir} from 'node:fs/promises';
import {BACKUP_TABLES_V6,validateBackup,recoveryPreview} from '../developer-backup.js';
import {PART_SIZE,multipartKey,encryptMultipartPart,decryptMultipartSet,decodePartPayload} from '../backup-parts.js';
const id='11111111-2222-4333-8444-555555555555',oid='aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee',pwd='Synthetic test passphrase only';
const tables=Object.fromEntries(BACKUP_TABLES_V6.map(k=>[k,[]]));
tables['public.inlist_v2_organizations']=[{id:oid,code:'QA'}];
// Synthetic >40 MiB: proves the multipart envelope can exceed the old download threshold.
tables['public.inlist_v2_audit']=[{org_id:oid,id:'test-audit',details:'x'.repeat(41*1024*1024)}];
const data={format:'inlist-company-backup',version:6,company_id:oid,company_code:'QA',backup_id:id,created_at:'2026-12-31T00:00:00Z',tables,row_counts:Object.fromEntries(Object.entries(tables).map(([k,v])=>[k,v.length]))};
const raw=new TextEncoder().encode(JSON.stringify(data)),salt=crypto.getRandomValues(new Uint8Array(16)),key=await multipartKey(pwd,salt);
const sha=Buffer.from(await crypto.subtle.digest('SHA-256',raw)).toString('hex'),meta={backup_id:id,part_count:Math.ceil(raw.length/PART_SIZE),total_bytes:raw.length,sha256:sha,part_size:PART_SIZE};
assert(raw.length>40*1024**2);let files=[];
for(let i=1;i<=meta.part_count;i++){const slice=raw.slice((i-1)*PART_SIZE,i*PART_SIZE);const payload={backup_id:id,index:i,plain_bytes:slice.length,payload:Buffer.from(slice).toString('base64')};assert.deepEqual(decodePartPayload(payload,meta,i),slice);files.push(await encryptMultipartPart(slice,meta,i,key,salt));slice.fill(0);}
const restored=validateBackup(await decryptMultipartSet([...files].reverse(),pwd),oid);assert.equal(restored.tables['public.inlist_v2_audit'][0].details.length,41*1024**2);assert.equal(recoveryPreview(restored,{id:oid,code:'QA'}).match,true);
await assert.rejects(decryptMultipartSet(files.slice(1),pwd),/Missing/);
await assert.rejects(decryptMultipartSet([files[0],...files.slice(0,-1)],pwd),/Missing/);
await assert.rejects(decryptMultipartSet(files,'incorrect passphrase'),/Incorrect/);
const broken=new Uint8Array(await files[0].arrayBuffer());broken[broken.length-1]^=1;
await assert.rejects(decryptMultipartSet([new Blob([broken]),...files.slice(1)],pwd),/damaged part/);
const alt={...meta,backup_id:'22222222-2222-4333-8444-555555555555'};
const mixed=await encryptMultipartPart(raw.slice(0,PART_SIZE),alt,1,key,salt);
await assert.rejects(decryptMultipartSet([mixed,...files.slice(1)],pwd),/mixed/);
if(process.env.V94_FIXTURES){await mkdir(process.env.V94_FIXTURES,{recursive:true});for(let i=0;i<files.length;i++)await writeFile(process.env.V94_FIXTURES+'/part-'+String(i+1).padStart(2,'0')+'.inlistpart',Buffer.from(await files[i].arrayBuffer()));}
raw.fill(0);console.log('PASS V94 >40 MiB synthetic encrypted set, out-of-order reconstruction, manifest, duplicate/missing/mixed/tampered parts and wrong password.');
