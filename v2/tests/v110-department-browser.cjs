const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {chromium}=require(process.env.PLAYWRIGHT_MODULE||'playwright-core');
const root=path.resolve(__dirname,'..'),oid='aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee',branch='10000000-0000-4000-8000-000000000001';
const me={id:'owner',name:'QA Owner',employee_code:'OWNER',role:'owner',enabled:true,branch_id:branch,developer_blocked_features:[],developer_matrix_reports:['attendance','roster','department_roster']};
const org={id:oid,code:'QA',name:'Synthetic Hospital',features:['roster','attendance','profile','notifications','reports'],report_export_mode:'feature',plan:'free',role_permissions:{},calendar_features:['roster','attendance'],employee_calendar_features:['roster','attendance']};
const staff={id:'rmo',name:'QA RMO',employee_code:'QA01',designation:'Doctor',department:'Nursing',role:'employee',enabled:true,branch_id:branch};
const date=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kolkata',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const rosterFixture={member_id:'rmo',work_date:date,published:true,is_weekly_off:false,shift_name:'Morning',start_at:date+'T08:00:00+05:30',end_at:date+'T14:00:00+05:30',shift_blocks:[{name:'Morning',type:'morning',place:'ICU',start_at:date+'T08:00:00+05:30',end_at:date+'T14:00:00+05:30'}]};
const notice={id:'notice',member_id:'owner',created_at:new Date().toISOString(),title:'Staff roster updated',body:'Employee: QA RMO (QA01)\nUpdated by: QA Admin (Admin)\nUpdated at: 10:00 AM IST',read_at:null};
(async()=>{const browser=await chromium.launch({executablePath:process.env.CHROME_BIN||await require(process.env.SPARTICUZ_MODULE||'@sparticuz/chromium').executablePath(),headless:true,args:['--no-sandbox','--disable-dev-shm-usage']});try{
for(const width of [390,1280]){const mobile=width===390,page=await browser.newPage({viewport:{width,height:mobile?844:900},isMobile:mobile,hasTouch:mobile,serviceWorkers:'block'}),calls=[],errors=[];page.on('pageerror',e=>errors.push(e.message));page.setDefaultTimeout(12000);
await page.addInitScript(()=>sessionStorage.setItem('inlist-v2-session:zfijctlfwdmtpftysore.supabase.co',JSON.stringify({access_token:'fixture',refresh_token:'fixture',expires_at:Math.floor(Date.now()/1000)+86400})));
await page.route('http://mock.invalid/**',async route=>{const url=new URL(route.request().url()),f=path.join(root,url.pathname==='/'?'index.html':url.pathname);if(!f.startsWith(root)||!fs.existsSync(f)||!fs.statSync(f).isFile())return route.fulfill({status:404,body:'Not found'});const mime={'.html':'text/html','.js':'application/javascript','.mjs':'application/javascript','.css':'text/css','.webmanifest':'application/manifest+json','.png':'image/png'}[path.extname(f)]||'application/octet-stream';await route.fulfill({status:200,contentType:mime,body:fs.readFileSync(f)});});
await page.route('https://zfijctlfwdmtpftysore.supabase.co/**',async route=>{const p=route.request().postDataJSON()||{},url=route.request().url();let r={ok:true};
if(url.endsWith('/inlist_v2_context'))r={developer:false,email:'owner@example.invalid',memberships:[{org_id:oid,organization:org.name,code:org.code,role:'owner'}],invitations:[]};
else if(url.endsWith('/inlist_v2_snapshot'))r={me,org,members:[me,staff],branches:[{id:branch,name:'Main',code:'MAIN'}],rosters:[],punches:[],requests:[],records:[],threads:[],notifications:[notice],punch_permissions:{geo:false,qr:false}};
else if(url.endsWith('/inlist_v2_register_report')){calls.push(p);r={company:org.name,code:org.code,holidays:[],next:null,rows:[{id:'rmo',name:'QA RMO',employee_code:'QA01',department:'Nursing',rosters:[rosterFixture],punches:[],leaves:[]}]};}
else if(url.endsWith('/inlist_v2_department_roster_import')){calls.push(p);if(p.p_action==='departments')r={departments:['Nursing']};else if(p.p_action==='template')r={rows:[{name:'QA Nurse',employee_code:'QA01',department:'Nursing'}],next:null};else if(p.p_action==='preview')r={rows:p.p_data.rows.map((x,i)=>({index:i+1,ok:true,existing:false,name:'QA Nurse',shift_name:x.code}))};else r={saved:p.p_data.rows.length};}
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
await page.locator('[data-act="department-roster-import"]').click();const dialog=page.locator('#dialog[open]');await dialog.waitFor();assert.match(await dialog.innerText(),/Department roster template/);
const setup=async()=>{await dialog.locator('[name=department]').selectOption('Nursing');await dialog.locator('[name=month]').fill('2027-01');await dialog.locator('[name=from_day]').fill('1');await dialog.locator('[name=to_day]').fill('3');};
await setup();const down=page.waitForEvent('download');await dialog.getByRole('button',{name:'Download Excel template'}).click();const file=await down;await file.saveAs(path.join(process.env.QA_OUTPUT||'/tmp','department-template-'+width+'.xlsx'));
const files=process.env.QA_FIXTURES;
for(const filename of ['IN-LIST-Roster-2027-01.csv','IN-LIST-Roster-2027-01.xlsx','text-roster.pdf']){
 await setup();await dialog.locator('[name=file]').setInputFiles(path.join(files,filename));await dialog.getByRole('button',{name:'Read file'}).click();await dialog.locator('[data-roster-field="place"]').first().waitFor({timeout:20000});assert.equal(await dialog.locator('[data-roster-field="place"]').first().inputValue(),'ICU');assert.equal(await dialog.locator('[data-roster-day="1"]').first().inputValue(),'E+N');
 if(await dialog.locator('[name=confirm_month]').count())await dialog.locator('[name=confirm_month]').check();await dialog.getByRole('button',{name:'Check staff & existing rosters'}).click();await dialog.getByRole('button',{name:'Save reviewed roster'}).waitFor();assert(calls.some(p=>p.p_action==='preview'&&p.p_data.department==='Nursing'&&p.p_data.rows[0].shift_blocks[0].place==='ICU'));
 await dialog.locator('[data-act="close-dialog"]').first().click();await page.locator('[data-act="department-roster-import"]').click();
}
await setup();await dialog.locator('[name=file]').setInputFiles(path.join(files,'scan-roster.pdf'));await dialog.getByRole('button',{name:'Read file'}).click();await dialog.locator('#roster-photo-grid').waitFor({timeout:20000});assert.match(await dialog.innerText(),/Align table/);
assert.deepEqual(errors,[]);await page.close();
}
console.log('V110 department Excel template and CSV, XLSX, text PDF and scanned PDF review on mobile/desktop passed');}finally{await browser.close();}})().catch(e=>{console.error(e);process.exitCode=1});
