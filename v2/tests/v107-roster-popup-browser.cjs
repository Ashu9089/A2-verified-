const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {chromium}=require(process.env.PLAYWRIGHT_MODULE||'playwright-core');
const root=path.resolve(__dirname,'..'),oid='aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee',branch='10000000-0000-4000-8000-000000000001';
const me={id:'owner',name:'QA Owner',employee_code:'OWNER',role:'owner',enabled:true,branch_id:branch,developer_blocked_features:[]};
const org={id:oid,code:'QA',name:'Synthetic Hospital',features:['roster','attendance','profile','notifications'],plan:'free',role_permissions:{},calendar_features:['roster','attendance'],employee_calendar_features:['roster','attendance']};
const staff={id:'rmo',name:'QA RMO',employee_code:'QA01',designation:'Doctor',department:'RMO',role:'employee',enabled:true,branch_id:branch};
const date=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kolkata',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const rosterFixture={member_id:'rmo',work_date:date,published:true,is_weekly_off:false,shift_name:'Morning',start_at:date+'T08:00:00+05:30',end_at:date+'T14:00:00+05:30',shift_blocks:[{name:'Morning',type:'morning',place:'ICU',start_at:date+'T08:00:00+05:30',end_at:date+'T14:00:00+05:30'}]};
const notice={id:'notice',member_id:'owner',created_at:new Date().toISOString(),title:'Staff roster updated',body:'Employee: QA RMO (QA01)\nUpdated by: QA Admin (Admin)\nUpdated at: 10:00 AM IST',read_at:null};
(async()=>{const browser=await chromium.launch({executablePath:process.env.CHROME_BIN||await require(process.env.SPARTICUZ_MODULE||'@sparticuz/chromium').executablePath(),headless:true,args:['--no-sandbox','--disable-dev-shm-usage']});try{
for(const width of [390,1280]){const mobile=width===390,page=await browser.newPage({viewport:{width,height:mobile?844:900},isMobile:mobile,hasTouch:mobile,serviceWorkers:'block'}),calls=[],errors=[];page.on('pageerror',e=>errors.push(e.message));page.setDefaultTimeout(12000);
await page.addInitScript(()=>sessionStorage.setItem('inlist-v2-session:zfijctlfwdmtpftysore.supabase.co',JSON.stringify({access_token:'fixture',refresh_token:'fixture',expires_at:Math.floor(Date.now()/1000)+86400})));
await page.route('http://mock.invalid/**',async route=>{const url=new URL(route.request().url()),f=path.join(root,url.pathname==='/'?'index.html':url.pathname);if(!f.startsWith(root)||!fs.existsSync(f)||!fs.statSync(f).isFile())return route.fulfill({status:404,body:'Not found'});const mime={'.html':'text/html','.js':'application/javascript','.css':'text/css','.webmanifest':'application/manifest+json','.png':'image/png'}[path.extname(f)]||'application/octet-stream';await route.fulfill({status:200,contentType:mime,body:fs.readFileSync(f)});});
await page.route('https://zfijctlfwdmtpftysore.supabase.co/**',async route=>{const p=route.request().postDataJSON()||{},url=route.request().url();let r={ok:true};
if(url.endsWith('/inlist_v2_context'))r={developer:false,email:'owner@example.invalid',memberships:[{org_id:oid,organization:org.name,code:org.code,role:'owner'}],invitations:[]};
else if(url.endsWith('/inlist_v2_snapshot'))r={me,org,members:[me,staff],branches:[{id:branch,name:'Main',code:'MAIN'}],rosters:[],punches:[],requests:[],records:[],threads:[],notifications:[notice],punch_permissions:{geo:false,qr:false}};
else if(url.endsWith('/inlist_v2_service_status'))r={organizations:[],maintenance:null};
else if(url.endsWith('/inlist_v2_hr_extension_permissions'))r={flags:{smart_roster:true}};
else if(url.endsWith('/inlist_v2_action')&&p.p_action==='calendar_read')r={month:p.p_data.month,rosters:p.p_data.member_id==='rmo'?[rosterFixture]:[],punches:[],holidays:[],leaves:[]};
else if(url.endsWith('/inlist_v2_roster_change_history')){calls.push('history');r={rows:[]};}
else if(url.endsWith('/inlist_v2_action')&&p.p_action==='notification_list')r={rows:[notice],unread:1};
await route.fulfill({status:200,headers:{'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'*'},contentType:'application/json',body:JSON.stringify(r)});});
await page.goto('http://mock.invalid/');
await page.getByRole('button',{name:'Open workspace'}).click();
await page.locator('.side [data-act="nav:dashboard"].active').waitFor({state:'attached'});
if(mobile)await page.locator('.topbar [data-act="menu"]:visible').first().click();
await page.locator('.side [data-act="nav:roster"]').click();
await page.locator('.cal-grid,.v91-grid').waitFor();
const select=page.locator('select[data-calendar-field=staff]');
if(await select.count())await select.selectOption('rmo');
else {const p=page.locator('select[data-calendar-field=member]');if(await p.count())await p.selectOption('rmo');}
await page.locator('[data-act="cal-date:roster:'+date+'"]').click();
if(mobile){await page.locator('[data-act="cal-detail:roster:'+date+'"]').click();}
const dialog=page.locator('#dialog[open]');
await dialog.waitFor();assert.match(await dialog.innerText(),/Duty place: ICU/);assert.doesNotMatch(await dialog.innerText(),/Roster change history|Updated by|Updated at/);assert(!calls.includes('history'));
await dialog.locator('[data-act="close-dialog"]').first().click();
if(mobile)await page.locator('.topbar [data-act="menu"]:visible').first().click();
await page.locator('.side [data-act="nav:notifications"]').click();
await page.locator('[data-act="notification-open:notice"]').waitFor();
assert.equal(await dialog.count(),0);
await page.locator('[data-act="notification-open:notice"]').click();
await dialog.waitFor();assert.match(await dialog.innerText(),/Updated by: QA Admin/);
assert.deepEqual(errors,[]);await page.close();
}
console.log('V107 owner roster date popup without history and inbox editor details on mobile and desktop passed');}finally{await browser.close();}})().catch(e=>{console.error(e);process.exitCode=1});
