const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),crypto=require('node:crypto');
const {chromium}=require(process.env.PLAYWRIGHT_MODULE||'playwright-core');
const root=path.resolve(__dirname,'..'),pwd='Synthetic-only test backup password',oid='aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee',bid='11111111-2222-4333-8444-555555555555',partSize=4*1024*1024;
const company={id:oid,name:'QA Hospital',code:'QA',org_type:'Hospital',active:true,plan:'free',max_staff:100,max_branches:2,edit_days:7,features:['profile'],staff_count:1,branch_count:1,role_permissions:{},developer_locked_fields:[],created_at:'2026-12-01T00:00:00Z'};
const b={id:'branch',org_id:oid,name:'Main',code:'MAIN',lat:25,lng:83,radius_m:100,developer_locked_fields:[]};
const overview={company,counts:{active:1,inactive:0,suspended:0,staff:1,owners:1},request_counts:{pending:0,leave:0,overtime:0,swap:0,correction:0},operations:{punches_today:0,roster_today:0,devices:0,threads:0,backups:0},branches:[b],audit:[]};
(async()=>{
 const {BACKUP_TABLES_V6}=await import('../developer-backup.js');
 const tables=Object.fromEntries(BACKUP_TABLES_V6.map(k=>[k,[]]));
 tables['public.inlist_v2_organizations']=[{id:oid,code:'QA'}];tables['public.inlist_v2_audit']=[{id:'qa',org_id:oid,details:'x'.repeat(4600000)}];
 const data={format:'inlist-company-backup',version:6,company_id:oid,company_code:'QA',backup_id:bid,created_at:'2026-12-31T00:00:00Z',tables,row_counts:Object.fromEntries(Object.entries(tables).map(([k,v])=>[k,v.length]))};
 const raw=Buffer.from(JSON.stringify(data)),meta={company_id:oid,company_code:'QA',backup_id:bid,created_at:data.created_at,expires_at:new Date(Date.now()+900000).toISOString(),part_count:Math.ceil(raw.length/partSize),total_bytes:raw.length,part_size:partSize,sha256:crypto.createHash('sha256').update(raw).digest('hex')};
 const exe=process.env.CHROME_BIN||await require(process.env.SPARTICUZ_MODULE||'@sparticuz/chromium').executablePath();
 const browser=await chromium.launch({executablePath:exe,headless:true,args:['--no-sandbox','--disable-dev-shm-usage']});
 try{
 const page=await browser.newPage({viewport:{width:390,height:844},isMobile:true,hasTouch:true,serviceWorkers:'block',acceptDownloads:true});const errors=[],calls=[];page.on('pageerror',e=>errors.push(e.message));
 await page.addInitScript(()=>sessionStorage.setItem('inlist-v2-session:zfijctlfwdmtpftysore.supabase.co',JSON.stringify({access_token:'fixture',refresh_token:'fixture',expires_at:Math.floor(Date.now()/1000)+86400})));
 await page.route('http://127.0.0.1/**',async route=>{const url=new URL(route.request().url()),f=path.join(root,url.pathname==='/'?'index.html':url.pathname);if(!f.startsWith(root)||!fs.existsSync(f)||!fs.statSync(f).isFile())return route.fulfill({status:404,body:'Not found'});const mime={'.html':'text/html','.js':'application/javascript','.css':'text/css','.webmanifest':'application/manifest+json','.png':'image/png'}[path.extname(f)]||'application/octet-stream';await route.fulfill({status:200,contentType:mime,body:fs.readFileSync(f)});});
 await page.route('https://zfijctlfwdmtpftysore.supabase.co/**',async route=>{
 const p=route.request().postDataJSON()||{},url=route.request().url();let r={ok:true};
 assert.ok(!JSON.stringify(p).includes(pwd),'passphrase must never reach API');calls.push({url,p});
 if(url.endsWith('/inlist_v2_context'))r={developer:true,email:'synthetic@example.invalid',memberships:[],invitations:[]};
 else if(url.endsWith('/inlist_v2_snapshot'))r={organizations:[company],email_summary:{}};
 else if(url.endsWith('/inlist_v2_service_status'))r={organizations:[],maintenance:null};
 else if(url.endsWith('/inlist_v2_console')&&p.p_action==='overview')r=overview;
 else if(url.endsWith('/inlist_v2_developer_manage')&&p.p_action==='company_get')r={company,version:'v',lockable:['name'],owners:[],branches:[b],counts:{total:1,active:1,joined:1,invited:0,inactive:0,suspended:0}};
 else if(url.endsWith('/inlist_v2_company_backup_parts')){if(p.p_action==='start')r=meta;else if(p.p_action==='part'){const i=p.p_data.index,bytes=raw.subarray((i-1)*partSize,i*partSize);r={backup_id:bid,index:i,plain_bytes:bytes.length,payload:bytes.toString('base64')};}}
 await route.fulfill({status:200,headers:{'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'*'},contentType:'application/json',body:JSON.stringify(r)});});
 await page.goto('http://127.0.0.1/');await page.getByRole('button',{name:'Open console'}).click();
 await page.locator('#main [data-act="dev-company:'+oid+'"]').first().click();await page.waitForTimeout(1200);if(!(await page.locator('.company-hero').count()))console.log('UI', (await page.locator('body').innerText()).slice(-1800),errors);await page.locator('.company-hero').waitFor({timeout:5000});
 await page.locator('#main [data-act="dev-full-backup:'+oid+'"]').first().click();
 await page.locator('[name=backup_mode]').selectOption('parts');await page.locator('[name=password]').fill(pwd);await page.locator('[name=repeat]').fill(pwd);await page.locator('[name=reason]').fill('Synthetic QA export');await page.locator('[name=confirmed]').check();
 await page.getByRole('button',{name:'Create & download encrypted backup'}).click();
 const files=[];for(let i=1;i<=meta.part_count;i++){const btn=page.getByRole('button',{name:'Download part '+i+' of '+meta.part_count});await btn.waitFor();const dl=page.waitForEvent('download');await btn.click();const d=await dl;const dst='/tmp/v94-browser-'+i+'.inlistpart';await d.saveAs(dst);files.push(dst);}
 await page.getByRole('heading',{name:'Multipart backup files prepared'}).waitFor();
 assert.ok(calls.some(x=>x.p.p_action==='finish'));
 await page.getByRole('button',{name:'Close',exact:true}).last().click();await page.locator('#dialog[open]').waitFor({state:'detached'});
 await page.locator('#main [data-act="dev-verify-backup:'+oid+'"]').first().click();
 await page.locator('input[name=archive]').setInputFiles(files);await page.locator('[name=password]').fill(pwd);
 await page.getByRole('button',{name:'Run recovery preview'}).click();await page.getByText('Identity and local checks passed',{exact:true}).waitFor();
 assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
 assert.deepEqual(errors,[]);console.log('PASS mobile mock: Master Developer export dropdown, one encrypted download at a time, server cleanup, complete-set recovery preview and no passphrase to API.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exit(1)});
