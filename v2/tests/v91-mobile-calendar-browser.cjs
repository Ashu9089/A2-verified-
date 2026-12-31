const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {chromium}=require(process.env.PLAYWRIGHT_MODULE||'playwright-core');
const root=path.resolve(__dirname,'..');
const me={id:'staff',name:'QA Staff',employee_code:'QA01',designation:'Staff Nurse',department:'Nursing',role:'employee',enabled:true,branch_id:'branch',developer_blocked_features:[]};
const org={id:'org',code:'QA',name:'Synthetic Hospital',features:['attendance','roster','qr','profile','notifications'],plan:'free',role_permissions:{},calendar_features:['attendance','roster'],employee_calendar_features:['attendance','roster']};
const types=['evening','evening','night','night','night','night','night','morning','morning','morning','off','off','evening','evening','evening','morning','morning','morning','night','night','night','evening','evening','evening','evening','morning','morning','morning','morning','off','off'];
const typeTime={morning:['08:00','14:00'],evening:['14:00','20:00'],night:['20:00','08:00']};
const rosters=types.map((type,i)=>{const date='2026-12-'+String(i+1).padStart(2,'0'),next=new Date(Date.UTC(2026,11,i+2)).toISOString().slice(0,10),off=type==='off',times=typeTime[type]||['00:00','00:01'],start_at=date+'T'+times[0]+':00+05:30',end_at=(type==='night'?next:date)+'T'+times[1]+':00+05:30',name=type[0].toUpperCase()+type.slice(1)+' Shift';return {member_id:me.id,work_date:date,is_weekly_off:off,published:true,shift_name:off?'Weekly Off':name,start_at,end_at,shift_blocks:off?[]:[{type,name,start_at,end_at,place:'ICU'}]};});
const punches=[{id:'pin',member_id:me.id,work_date:'2026-12-26',direction:'in',punch_at:'2026-12-26T08:00:00+05:30',source:'biometric'},{id:'pout',member_id:me.id,work_date:'2026-12-26',direction:'out',punch_at:'2026-12-26T14:00:00+05:30',source:'qr'}];
(async()=>{
 const exe=process.env.CHROME_BIN||await require(process.env.SPARTICUZ_MODULE||'@sparticuz/chromium').executablePath();
 const browser=await chromium.launch({executablePath:exe,headless:true,args:['--no-sandbox','--disable-dev-shm-usage']});
 try{
 for(const mobile of [true,false]){
 const page=await browser.newPage({viewport:{width:mobile?390:1280,height:mobile?844:900},isMobile:mobile,hasTouch:mobile,serviceWorkers:'block'});const errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.addInitScript(()=>sessionStorage.setItem('inlist-v2-session:zfijctlfwdmtpftysore.supabase.co',JSON.stringify({access_token:'fixture',refresh_token:'fixture',expires_at:Math.floor(Date.now()/1000)+86400})));
 await page.route('http://mock.invalid/**',async route=>{const url=new URL(route.request().url()),f=path.join(root,url.pathname==='/'?'index.html':url.pathname);if(!f.startsWith(root)||!fs.existsSync(f)||!fs.statSync(f).isFile())return route.fulfill({status:404,body:'Not found'});const mime={'.html':'text/html','.js':'application/javascript','.css':'text/css','.webmanifest':'application/manifest+json','.png':'image/png'}[path.extname(f)]||'application/octet-stream';await route.fulfill({status:200,contentType:mime,body:fs.readFileSync(f)});});
 let month='2026-12';
 await page.route('https://zfijctlfwdmtpftysore.supabase.co/**',async route=>{
 const p=route.request().postDataJSON()||{},url=route.request().url();let r={ok:true};
 if(url.endsWith('/inlist_v2_context'))r={developer:false,email:'staff@example.invalid',memberships:[{org_id:'org',organization:org.name,code:org.code,role:'employee'}],invitations:[]};
 else if(url.endsWith('/inlist_v2_snapshot'))r={me,org,members:[me],branches:[{id:'branch',name:'MAIN'}],rosters,punches,requests:[],records:[],threads:[],notifications:[],punch_permissions:{geo:false,qr:true},swap_policy:{developer_enabled:true,owner_enabled:true,limit:3,advance_days:31},chat_permissions:{chat:false}};
 else if(url.endsWith('/inlist_v2_service_status'))r={organizations:[],maintenance:null};
 else if(url.endsWith('/inlist_v2_action')&&p.p_action==='calendar_read'){month=p.p_data.month;r={month,rosters:month==='2026-12'?rosters:[],punches:month==='2026-12'?punches:[],holidays:[],leaves:[]};}
 await route.fulfill({status:200,headers:{'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'*'},contentType:'application/json',body:JSON.stringify(r)});});
 await page.goto('http://mock.invalid/');
 await page.getByRole('button',{name:'Open workspace'}).click();
 if(mobile)await page.locator('#main [data-act="nav:roster"]').first().click();else await page.locator('.side [data-act="nav:roster"]').click();
 await page.locator('.cal-grid').waitFor();
 if(month!=='2026-12'){await page.locator('[data-act="cal-month-picker:roster"]').click();await page.locator('input[name=month]').fill('2026-12');await page.getByRole('button',{name:'Show month'}).click();await page.locator('[data-act="cal-date:roster:2026-12-26"]').waitFor();}
 assert.equal(await page.locator('.v91-calendar').count(),mobile?1:0);
 await page.locator('[data-act="cal-date:roster:2026-12-26"]').click();
 if(mobile){
   await page.locator('#v91-selected-day').getByText('26 Dec · Saturday',{exact:true}).waitFor();assert.equal(await page.locator('#dialog').evaluate(d=>d.open),false);
   assert.equal(await page.locator('#v91-selected-day').getByText('Duty place: ICU',{exact:true}).count(),1);
   assert.equal(await page.evaluate(()=>document.querySelector('.v91-grid').getBoundingClientRect().top<document.querySelector('#v91-selected-day').getBoundingClientRect().top&&document.querySelector('#v91-selected-day').getBoundingClientRect().top<document.querySelector('.cal-summary').getBoundingClientRect().top),true);
   assert.equal(await page.locator('[data-act="qr-punch"]').count()>0,true);
   assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
   await page.screenshot({path:'/tmp/inlist-v91-roster-mobile.png'});
   await page.locator('[data-act="cal-view:roster:list"]').click();await page.locator('.v91-day-list').waitFor();
   await page.locator('[data-act="cal-view:roster:calendar"]').click();
   await page.locator('[data-act="cal-month:roster:next"]').click();await page.locator('[data-act="cal-date:roster:2027-01-01"]').waitFor();
   await page.locator('[data-act="cal-month:roster:reset"]').click();
   await page.locator('.mobile-bottom [data-act="nav:attendance"]').click();
 }else{
   await page.locator('#dialog').getByText('Duty place: ICU',{exact:true}).waitFor();
   assert.equal(await page.evaluate(()=>document.querySelector('.cal-summary').getBoundingClientRect().top<document.querySelector('.cal-grid').getBoundingClientRect().top),true);
   await page.locator('#dialog [data-act="close-dialog"]').first().click();await page.locator('.side [data-act="nav:attendance"]').click();
 }
 await page.locator('.cal-grid').waitFor();
 if(month!=='2026-12'){await page.locator('[data-act="cal-month-picker:attendance"]').click();await page.locator('input[name=month]').fill('2026-12');await page.getByRole('button',{name:'Show month'}).click();}
 await page.locator('[data-act="cal-date:attendance:2026-12-26"]').click();
 if(mobile){await page.locator('#v91-selected-day').getByText('26 Dec · Saturday',{exact:true}).waitFor();assert.match(await page.locator('#v91-selected-day').innerText(),/Punch IN[\s\S]*Biometric[\s\S]*Punch OUT[\s\S]*QR/i);await page.screenshot({path:'/tmp/inlist-v91-attendance-mobile.png'});await page.setViewportSize({width:320,height:720});assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);await page.locator('[data-act="cal-detail:attendance:2026-12-26"]').click();await page.locator('#dialog').getByText('Paired attendance records',{exact:true}).waitFor();}
 else await page.locator('#dialog').getByText('Paired attendance records',{exact:true}).waitFor();
 assert.deepEqual(errors,[]);await page.close();
 }
 console.log('PASS V91 real app entry, mobile 390/320 no overflow, actual selected detail, list/month/undo, QR retained, desktop classic layout and dialog.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exit(1)});
