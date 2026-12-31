const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {chromium}=require(process.env.PLAYWRIGHT_MODULE||'playwright-core');
const root=path.resolve(__dirname,'..');
const flags={chat:true,upload:true,delete:true,block:true,request:true,send:true};
const emp={id:'staff',name:'QA Staff',employee_code:'QA01',role:'employee',enabled:true,branch_id:'branch',developer_blocked_features:[]};
const peer={id:'peer',name:'QA Nurse',employee_code:'QA02',designation:'Staff Nurse',department:'Nursing',enabled:true,role:'employee',branch_id:'branch'};
const t={id:'thread',status:'accepted',sender_id:'staff',recipient_id:'peer',blocked_by:null};
const org={id:'org',code:'QA',name:'Synthetic Hospital',features:['attendance','roster','leave','chat','profile','notifications'],plan:'free',role_permissions:{},calendar_features:['attendance','roster'],employee_calendar_features:['attendance','roster']};
const org2={...org,id:'other-org',name:'Other Hospital',code:'QA2'};
const noticeId='11111111-2222-4333-8444-555555555555';
const msg={id:'msg',sender_id:'peer',body:'Synthetic message',created_at:new Date().toISOString()};
const roster={member_id:'staff',work_date:'2026-12-26',shift_name:'Morning Shift',start_at:'2026-12-26T08:00:00+05:30',end_at:'2026-12-26T14:00:00+05:30',published:true,shift_blocks:[{type:'morning',name:'Morning Shift',start_at:'2026-12-26T08:00:00+05:30',end_at:'2026-12-26T14:00:00+05:30',place:'ICU'}]};
(async()=>{
 const exe=process.env.CHROME_BIN||await require(process.env.SPARTICUZ_MODULE||'@sparticuz/chromium').executablePath();
 const browser=await chromium.launch({executablePath:exe,headless:true,args:['--no-sandbox','--disable-dev-shm-usage']});
 try{for(const mobile of [true,false]){
 const page=await browser.newPage({viewport:{width:mobile?390:1280,height:mobile?844:900},isMobile:mobile,hasTouch:mobile,serviceWorkers:'block'});const errors=[];page.on('pageerror',e=>errors.push(e.message));const calls=[];
 await page.addInitScript(()=>sessionStorage.setItem('inlist-v2-session:zfijctlfwdmtpftysore.supabase.co',JSON.stringify({access_token:'fixture',refresh_token:'fixture',expires_at:Math.floor(Date.now()/1000)+86400})));
 await page.route('http://mock.invalid/**',async route=>{const url=new URL(route.request().url()),f=path.join(root,url.pathname==='/'?'index.html':url.pathname);if(!f.startsWith(root)||!fs.existsSync(f)||!fs.statSync(f).isFile())return route.fulfill({status:404,body:'Not found'});const mime={'.html':'text/html','.js':'application/javascript','.css':'text/css','.webmanifest':'application/manifest+json','.png':'image/png'}[path.extname(f)]||'application/octet-stream';await route.fulfill({status:200,contentType:mime,body:fs.readFileSync(f)});});
 await page.route('https://zfijctlfwdmtpftysore.supabase.co/**',async route=>{
 const p=route.request().postDataJSON()||{},url=route.request().url();let r={ok:true};calls.push({url,p});
 if(url.endsWith('/inlist_v2_context'))r={developer:false,email:'staff@example.invalid',memberships:[org,org2].map(o=>({org_id:o.id,organization:o.name,code:o.code,role:'employee'})),invitations:[]};
 else if(url.endsWith('/inlist_v2_snapshot')){const o=p.p_org==='other-org'?org2:org;r={me:emp,org:o,members:[emp,peer],branches:[{id:'branch',name:'MAIN'}],rosters:[],punches:[],requests:[],records:[],threads:[],notifications:[],chat_permissions:flags};}
 else if(url.endsWith('/inlist_v2_notification_link'))r={org_id:'org',notification:{id:noticeId,title:'QA workflow notice',body:'Synthetic notice',created_at:new Date().toISOString()}};
 else if(url.endsWith('/inlist_v2_service_status'))r={organizations:[],maintenance:null};
 else if(url.endsWith('/inlist_v2_action')){
 const d=p.p_data||{};
 if(p.p_action==='notification_read')r={unread:0,read_at:new Date().toISOString()};
 if(p.p_action==='notification_list')r={rows:[],unread:0};
 if(p.p_action==='calendar_read')r={month:d.month,rosters:d.month==='2026-12'?[roster]:[],punches:[],holidays:[],leaves:[]};
 if(p.p_action==='chat_contacts')r={flags,rows:[{...peer,thread_id:'thread',...t,id:'peer'}]};
 if(p.p_action==='chat_poll')r={flags,thread:t,peer_available:true,typing:false,tag:'1',messages:[msg]};
 }
 await route.fulfill({status:200,headers:{'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'*'},contentType:'application/json',body:JSON.stringify(r)});});
 const route=async expected=>{await page.waitForFunction(p=>history.state?.inlistNavigation?.route?.page===p,expected);};
 const active=async expected=>{await route(expected);await page.locator('.side [data-act="nav:'+expected+'"].active').waitFor({state:'attached'});};
 const navigate=async pageName=>{if(mobile){await page.locator('.topbar [data-act="menu"]:visible').first().click();await page.locator('.side [data-act="nav:'+pageName+'"]').click();}else await page.locator('.side [data-act="nav:'+pageName+'"]').click();await active(pageName);};
 await page.goto('http://mock.invalid/');
 await page.locator('[data-act="open-org:org"]').click();await active('dashboard');
 await navigate('attendance');await page.locator('.cal-grid').waitFor();
 const before=await page.evaluate(()=>history.length);
 // Refresh the page data, not browser history; it must not add duplicate screen entries.
 await page.locator('#main [data-act="refresh"]').click();await page.locator('.cal-grid').waitFor();assert.equal(await page.evaluate(()=>history.length),before);
 // Real browser traversal: back returns dashboard, forward restores attendance.
 await page.goBack();await active('dashboard');await page.goForward();await active('attendance');await page.locator('.cal-grid').waitFor();
 const date=await page.locator('.cal-cell').first().getAttribute('data-act');await page.locator('[data-act="'+date+'"]').click();
 if(mobile){await page.locator('#v91-selected-day').waitFor();await page.locator('#v91-selected-day [data-act^="cal-detail:"]').click();}
 await page.locator('#dialog[open]').waitFor();await page.waitForFunction(()=>history.state?.inlistNavigation?.overlay==='dialog');
 await page.goBack();await page.locator('#dialog[open]').waitFor({state:'detached'});await active('attendance');
 if(mobile)assert.equal(await page.locator('[data-act="'+date+'"]').getAttribute('aria-pressed'),'true');
 // History forward for a dismissed modal must not replay or submit anything.
 await page.goForward();await active('attendance');await page.waitForFunction(()=>!history.state?.inlistNavigation?.overlay);
 assert.equal(await page.locator('#dialog').evaluate(d=>d.open),false);
 await navigate('roster');await page.locator('.cal-grid').waitFor();await page.goBack();await active('attendance');
 await navigate('more');await page.locator('#main [data-act="nav:chat"]').click();await active('chat');
 await page.locator('.v90-contact').click();await page.getByText('Synthetic message',{exact:true}).waitFor();
 assert.equal(await page.evaluate(()=>history.state.inlistNavigation.route.peer),'peer');await page.goBack();await page.locator('.v90-chat-placeholder').waitFor({state:'attached'});await page.waitForFunction(()=>history.state.inlistNavigation.route.peer===null);
 await page.goForward();await page.getByText('Synthetic message',{exact:true}).waitFor();
 await page.locator('[data-act="chat-back"]').click();await page.waitForFunction(()=>history.state.inlistNavigation.route.peer===null);await page.locator('.v90-chat-placeholder').waitFor({state:'attached'});
 await page.goBack();await active('more');
 // Explicit workspace switch gets a new history generation. Going back cannot reopen old data.
 if(mobile){await page.locator('.topbar [data-act="menu"]:visible').first().click();await page.locator('.side [data-act="workspaces"]').click();}
 else await page.locator('.topbar [data-act="workspaces"]').click();
 await page.locator('[data-act="open-org:other-org"]').waitFor();await page.locator('[data-act="open-org:other-org"]').click();await active('dashboard');
 assert.equal(await page.evaluate(()=>history.state.inlistNavigation.route.org),'other-org');
 await page.goBack();await page.locator('.org-picker').waitFor();await page.goBack();await page.locator('.org-picker').waitFor();
 assert.equal(await page.locator('.org-picker').count(),1);
 assert.ok(!calls.some(c=>/logout/.test(c.url)));
 // Direct workflow-email link: removing the query must preserve modal navigation state.
 await page.goto('http://mock.invalid/?notification='+noticeId);
 await page.getByRole('heading',{name:'QA workflow notice'}).waitFor();
 await page.waitForFunction(()=>!location.search.includes('notification')&&history.state?.inlistNavigation?.overlay==='dialog');
 await page.goBack();await page.locator('#dialog[open]').waitFor({state:'detached'});await active('notifications');
 await navigate('attendance');await page.goBack();await active('notifications');
 // An explicit sign-out is different from Back; stale entries must never restore the session.
 if(mobile){await page.locator('.topbar [data-act="menu"]:visible').first().click();await page.locator('.side [data-act="logout"]').click();}
 else await page.locator('.topbar [data-act="logout"]').click();
 await page.locator('#auth-form').waitFor();
 await page.goBack();await page.locator('#auth-form').waitFor();
 assert.equal(await page.locator('#main').count(),0);
 assert.deepEqual(errors,[]);await page.close();
 }
 console.log('PASS: real browser Back/Forward on mobile and desktop, calendar detail, chat conversation/list, no duplicate refresh, no stale workspace/forced logout.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exit(1)});
