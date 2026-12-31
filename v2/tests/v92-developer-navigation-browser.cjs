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
 try{const page=await browser.newPage({viewport:{width:1280,height:900},serviceWorkers:'block'});const errors=[];page.on('pageerror',e=>errors.push(e.message));let companyLoads=0;
 await page.addInitScript(()=>sessionStorage.setItem('inlist-v2-session:zfijctlfwdmtpftysore.supabase.co',JSON.stringify({access_token:'fixture',refresh_token:'fixture',expires_at:Math.floor(Date.now()/1000)+86400})));
 await page.route('http://mock.invalid/**',async route=>{const url=new URL(route.request().url()),f=path.join(root,url.pathname==='/'?'index.html':url.pathname);if(!f.startsWith(root)||!fs.existsSync(f)||!fs.statSync(f).isFile())return route.fulfill({status:404,body:'Not found'});const mime={'.html':'text/html','.js':'application/javascript','.css':'text/css','.webmanifest':'application/manifest+json','.png':'image/png'}[path.extname(f)]||'application/octet-stream';await route.fulfill({status:200,contentType:mime,body:fs.readFileSync(f)});});
 await page.route('https://zfijctlfwdmtpftysore.supabase.co/**',async route=>{
 const p=route.request().postDataJSON()||{},url=route.request().url();let r={ok:true};
 if(url.endsWith('/inlist_v2_context'))r={developer:true,email:'master@example.invalid',memberships:[{org_id:company.id,organization:company.name,code:company.code,role:'owner'}],invitations:[]};
 else if(url.endsWith('/inlist_v2_snapshot'))r=p.p_org?{me:owner,org:company,members:[owner],branches:[branch],rosters:[],punches:[],requests:[],records:[],threads:[],notifications:[]}: {organizations:[company],email_summary:{}};
 else if(url.endsWith('/inlist_v2_console')&&p.p_action==='overview'){companyLoads++;r=overview;}
 else if(url.endsWith('/inlist_v2_developer_manage')&&p.p_action==='company_get')r={company,version:'v',lockable:['name'],owners:[owner],branches:[branch],counts:{total:1,active:1,joined:1,invited:0,inactive:0,suspended:0}};
 else if(url.endsWith('/inlist_v2_service_status'))r={organizations:[],maintenance:null};
 else if(url.endsWith('/inlist_v2_action')&&p.p_action==='calendar_read')r={month:p.p_data.month,rosters:[],punches:[],holidays:[],leaves:[]};
 else if(url.endsWith('/inlist_v2_control')&&p.p_action==='staff')r={rows:[owner]};
 await route.fulfill({status:200,headers:{'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'*'},contentType:'application/json',body:JSON.stringify(r)});});
 await page.goto('http://mock.invalid/');await page.getByRole('button',{name:'Open console'}).click();
 const active=async p=>{await page.locator('.side [data-act="nav:'+p+'"].active').waitFor({state:'attached'});};
 await active('dashboard');await page.locator('.side [data-act="nav:organizations"]').click();await active('organizations');
 await page.locator('#main [data-act="dev-company:company"]').click();await page.locator('#main .company-hero').waitFor();assert.equal(await page.evaluate(()=>history.state.inlistNavigation.route.company),'company');
 await page.locator('#main [data-act="control-staff:company"]').first().click();await page.locator('#dialog[open]').waitFor();await page.goBack();await page.locator('#dialog[open]').waitFor({state:'detached'});await page.locator('#main .company-hero').waitFor();
 await page.goBack();await page.locator('#main .company-card').waitFor();const before=companyLoads;
 await page.goForward();await page.locator('#main .company-hero').waitFor();assert(companyLoads>before);
 // In-app All companies removes the detail route instead of pushing a loop.
 await page.locator('#main [data-act="dev-back"]').click();await page.locator('#main .company-card').waitFor();
 await page.goBack();await active('dashboard');
 await page.locator('.side [data-act="nav:email"]').click();await active('email');await page.goBack();await active('dashboard');
 assert.deepEqual(errors,[]);
 console.log('PASS developer dashboard, organization detail, staff dialog, fresh scoped Forward, and email Back.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exit(1)});
