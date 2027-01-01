const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {chromium}=require(process.env.PLAYWRIGHT_MODULE||'playwright-core');
const root=path.resolve(__dirname,'..');
const company={id:'company',name:'Synthetic Hospital',code:'QA01',org_type:'Hospital',active:true,created_at:'2026-12-01T00:00:00Z',plan:'free',max_staff:100,max_branches:2,features:['attendance','roster','reports','profile'],staff_count:1,branch_count:1,role_permissions:{hr:[],admin:[],incharge:[]},developer_locked_fields:[],edit_days:7};
const branch={id:'branch',org_id:company.id,name:'Main',code:'MAIN',lat:25,lng:83,radius_m:100,developer_locked_fields:[]};
const overview={company,counts:{active:1,inactive:0,suspended:0,staff:1,owners:1},request_counts:{pending:0,leave:0,overtime:0,swap:0,correction:0},operations:{punches_today:1,roster_today:1,devices:0,threads:0,backups:0},branches:[branch],audit:[]};
const owner={id:'owner',name:'QA Owner',employee_code:'OWNER',role:'owner',enabled:true,branch_id:branch.id};
(async()=>{
 const exe=process.env.CHROME_BIN||await require(process.env.SPARTICUZ_MODULE||'@sparticuz/chromium').executablePath();
 const browser=await chromium.launch({executablePath:exe,headless:true,args:['--no-sandbox','--disable-dev-shm-usage']});
 try{for(const width of [320,390,1280]){const mobile=width<800;const page=await browser.newPage({viewport:{width,height:900},isMobile:mobile,hasTouch:mobile,serviceWorkers:'block'});const errors=[];page.on('pageerror',e=>errors.push(e.message));let companyLoads=0;
 const staff=[{id:'staff-a',name:'QA Nurse <one>',employee_code:'QA101',role:'employee',active:true,joined:true,mode:'inherit'},{id:'staff-b',name:'QA Doctor',employee_code:'QA102',role:'employee',active:true,joined:true,mode:'inherit'}];let enabled=false;const calls=[];
 await page.addInitScript(()=>sessionStorage.setItem('inlist-v2-session:zfijctlfwdmtpftysore.supabase.co',JSON.stringify({access_token:'fixture',refresh_token:'fixture',expires_at:Math.floor(Date.now()/1000)+86400})));
 await page.route('http://mock.invalid/**',async route=>{const url=new URL(route.request().url()),f=path.join(root,url.pathname==='/'?'index.html':url.pathname);if(!f.startsWith(root)||!fs.existsSync(f)||!fs.statSync(f).isFile())return route.fulfill({status:404,body:'Not found'});const mime={'.html':'text/html','.js':'application/javascript','.css':'text/css','.webmanifest':'application/manifest+json','.png':'image/png'}[path.extname(f)]||'application/octet-stream';await route.fulfill({status:200,contentType:mime,body:fs.readFileSync(f)});});
 await page.route('https://zfijctlfwdmtpftysore.supabase.co/**',async route=>{
 const p=route.request().postDataJSON()||{},url=route.request().url();let r={ok:true};
 if(url.endsWith('/inlist_v2_context'))r={developer:true,email:'master@example.invalid',memberships:[{org_id:company.id,organization:company.name,code:company.code,role:'owner'}],invitations:[]};
 else if(url.endsWith('/inlist_v2_snapshot'))r=p.p_org?{me:owner,org:company,members:[owner],branches:[branch],rosters:[],punches:[],requests:[],records:[],threads:[],notifications:[]}: {organizations:[company],email_summary:{}};
 else if(url.endsWith('/inlist_v2_console')&&p.p_action==='overview'){companyLoads++;r=overview;}
 else if(url.endsWith('/inlist_v2_developer_manage')&&p.p_action==='company_get')r={company,version:'v',lockable:['name'],owners:[owner],branches:[branch],counts:{total:1,active:1,joined:1,invited:0,inactive:0,suspended:0}};
 else if(url.endsWith('/inlist_v2_workflow_email')){
 calls.push(p);
 const d=p.p_data||{};
 if(p.p_action==='get')r={company:company.name,code:company.code,enabled,overrides:staff.filter(x=>x.mode!=='inherit').length};
 if(p.p_action==='staff_list')r={company:company.name,enabled,rows:staff.filter(x=>!d.q||[x.name,x.employee_code].some(y=>y.toLowerCase().includes(d.q.toLowerCase()))).map(x=>({...x,allowed:x.mode==='inherit'?enabled:x.mode==='allow'})),next:null};
 if(p.p_action==='staff_set'){const m=staff.find(x=>x.id===d.member_id);assert.equal(m.mode,d.expected);m.mode=d.mode;r={enabled,mode:m.mode};}
 if(p.p_action==='set'){enabled=d.enabled;staff.forEach(x=>x.mode='inherit');r={enabled};}
 }
 else if(url.endsWith('/inlist_v2_service_status'))r={organizations:[],maintenance:null};
 else if(url.endsWith('/inlist_v2_action')&&p.p_action==='calendar_read')r={month:p.p_data.month,rosters:[],punches:[],holidays:[],leaves:[]};
 else if(url.endsWith('/inlist_v2_control')&&p.p_action==='staff')r={rows:[owner]};
 await route.fulfill({status:200,headers:{'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'*'},contentType:'application/json',body:JSON.stringify(r)});});
 await page.goto('http://mock.invalid/');await page.getByRole('button',{name:'Open console'}).click();
 const active=async p=>{await page.locator('.side [data-act="nav:'+p+'"].active').waitFor({state:'attached'});};
 await active('dashboard');if(mobile)await page.locator('.topbar [data-act="menu"]:visible').first().click();
 await page.locator('.side [data-act="nav:organizations"]').click();await active('organizations');
 await page.locator('#main [data-act="dev-company:company"]').click();await page.locator('#main .company-hero').waitFor();
 const open=async()=>{await page.locator('#main [data-act="platform-workflow-email:company"]').first().click();await page.getByRole('heading',{name:/Workflow email permission ·/}).waitFor();};
 await open();const dialog=page.locator('#dialog[open]');assert.match(await dialog.innerText(),/All Staff ON \/ OFF/);
 await dialog.getByRole('button',{name:'Individual staff permissions'}).click();await page.getByRole('heading',{name:/Individual email permissions ·/}).waitFor();
 await dialog.locator('[name=q]').fill('qa101');await dialog.getByRole('button',{name:'Search',exact:true}).click();
 await page.waitForFunction(()=>document.querySelectorAll('#dialog [data-act*=":edit-"]').length===1);
 assert.match(await dialog.innerText(),/QA101 · QA Nurse <one>/);assert(!((await dialog.innerText()).includes('QA102')));
 await dialog.getByRole('button',{name:'Edit',exact:true}).click();await page.getByRole('heading',{name:/Email permission · QA101/}).waitFor();
 await dialog.locator('[name=mode]').selectOption('allow');await dialog.locator('[name=reason]').fill('QA allow selected only');await dialog.getByRole('button',{name:'Save individual permission'}).click();
 await dialog.waitFor({state:'detached'});assert.equal(staff[0].mode,'allow');assert.equal(staff[1].mode,'inherit');assert.equal(enabled,false);
 await open();assert.match(await dialog.innerText(),/clears 1 individual overrides/);
 await dialog.locator('[name=enabled]').check();await dialog.locator('[name=reason]').fill('QA all staff ON');await dialog.getByRole('button',{name:'Save All Staff email permission'}).click();await dialog.waitFor({state:'detached'});assert.equal(enabled,true);assert(staff.every(x=>x.mode==='inherit'));
 await open();await dialog.getByRole('button',{name:'Individual staff permissions'}).click();await page.getByRole('heading',{name:/Individual email permissions ·/}).waitFor();await dialog.locator('[data-act="platform-workflow-email:company:edit-staff-b"]').click();await dialog.locator('[name=mode]').selectOption('deny');await dialog.locator('[name=reason]').fill('QA deny selected only');await dialog.getByRole('button',{name:'Save individual permission'}).click();await dialog.waitFor({state:'detached'});
 assert.equal(staff[1].mode,'deny');assert.equal(staff[0].mode,'inherit');assert.equal(enabled,true);
 assert.deepEqual(calls.filter(x=>x.p_action==='staff_set').map(x=>[x.p_org,x.p_data.member_id,x.p_data.mode]),[['company','staff-a','allow'],['company','staff-b','deny']]);
 assert.deepEqual(errors,[]);await page.close();
 }
 console.log('PASS V106 actual app Developer company entry, All Staff and individual email form search/save at 320/390 mobile and 1280 desktop, isolated selected permission and all reset.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exit(1)});
