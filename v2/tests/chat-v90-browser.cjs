const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {chromium}=require(process.env.PLAYWRIGHT_MODULE||'playwright-core');
const root=path.resolve(__dirname,'..');
const flags={chat:true,upload:true,delete:true,block:true,request:true,send:true};
const me={id:'staff',name:'QA Staff',employee_code:'QA01',role:'employee',enabled:true,branch_id:'branch',developer_blocked_features:[]};
const peer={id:'peer',name:'QA Nurse',employee_code:'QA02',designation:'Staff Nurse',department:'Nursing',enabled:true,role:'employee',branch_id:'branch'};
const other={id:'other',name:'QA Doctor',employee_code:'QA03',designation:'Doctor',enabled:true,role:'employee',branch_id:'branch'};
const org={id:'org',code:'QA',name:'Synthetic Hospital',features:['chat','profile','notifications'],plan:'free',role_permissions:{},calendar_features:[],employee_calendar_features:[]};
const t={id:'thread',status:'accepted',sender_id:'staff',recipient_id:'peer',blocked_by:null};
let msgs=[{id:'first',sender_id:'staff',body:'Earlier message',created_at:new Date(Date.now()-360000).toISOString()},{id:'new',sender_id:'staff',body:'New message',created_at:new Date().toISOString()}],calls=[],typing=true,tag=0;
(async()=>{
 const exe=process.env.CHROME_BIN||await require(process.env.SPARTICUZ_MODULE||'@sparticuz/chromium').executablePath();
 const browser=await chromium.launch({executablePath:exe,headless:true,args:['--no-sandbox','--disable-dev-shm-usage']});
 try{
 const page=await browser.newPage({viewport:{width:390,height:844},isMobile:true,hasTouch:true,serviceWorkers:'block'});const errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.addInitScript(()=>sessionStorage.setItem('inlist-v2-session:zfijctlfwdmtpftysore.supabase.co',JSON.stringify({access_token:'fixture',refresh_token:'fixture',expires_at:Math.floor(Date.now()/1000)+86400})));
 await page.route('http://mock.invalid/**',async route=>{const url=new URL(route.request().url()),f=path.join(root,url.pathname==='/'?'index.html':url.pathname);if(!f.startsWith(root)||!fs.existsSync(f)||!fs.statSync(f).isFile())return route.fulfill({status:404,body:'Not found'});const mime={'.html':'text/html','.js':'application/javascript','.css':'text/css','.webmanifest':'application/manifest+json','.png':'image/png'}[path.extname(f)]||'application/octet-stream';await route.fulfill({status:200,contentType:mime,body:fs.readFileSync(f)});});
 await page.route('https://zfijctlfwdmtpftysore.supabase.co/**',async route=>{
 const p=route.request().postDataJSON()||{},url=route.request().url();let r={ok:true};calls.push(p);
 if(url.endsWith('/inlist_v2_context'))r={developer:false,email:'staff@example.invalid',memberships:[{org_id:'org',organization:org.name,code:org.code,role:'employee'}],invitations:[]};
 else if(url.endsWith('/inlist_v2_snapshot'))r={me,org,members:[me,peer,other],branches:[{id:'branch',name:'MAIN'}],rosters:[],punches:[],requests:[],records:[],threads:[],notifications:[],chat_permissions:flags};
 else if(url.endsWith('/inlist_v2_service_status'))r={organizations:[],maintenance:null};
 else if(url.endsWith('/inlist_v2_action')){
 const d=p.p_data;
 if(p.p_action==='chat_contacts'){r={flags,rows:[{...peer,thread_id:'thread',...t,id:'peer'},{...other}].filter(x=>(x.name+' '+x.employee_code).toLowerCase().includes((d.q||'').toLowerCase()))};}
 if(p.p_action==='chat_poll'){r={flags,thread:t,peer_available:true,typing,tag:String(tag),messages:d.tag===String(tag)?null:msgs};}
 if(p.p_action==='message_send'){msgs.push({id:'sent',sender_id:'staff',body:d.body,created_at:new Date().toISOString()});tag++;r={ok:true};}
 if(p.p_action==='message_delete'){msgs=msgs.filter(m=>m.id!==d.id);tag++;r={ok:true};}
 }
 await route.fulfill({status:200,headers:{'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'*'},contentType:'application/json',body:JSON.stringify(r)});});
 await page.goto('http://mock.invalid/');
 await page.getByRole('button',{name:'Open workspace'}).click();
 // Main mobile path: More > Chat; use its actual nav button if already visible.
 await page.locator('#main [data-act="nav:more"]').first().click();
 await page.locator('#main [data-act="nav:chat"]').click();
 await page.getByText('QA Nurse',{exact:true}).waitFor();
 assert.equal(await page.locator('#chat-text').count(),0);
 assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
 await page.locator('#v90-chat-search').fill('QA02');
 await page.waitForFunction(()=>document.querySelectorAll('.v90-contact').length===1);
 await page.locator('.v90-contact').click();
 await page.getByText('Earlier message',{exact:true}).waitFor();
 assert.equal(await page.locator('.v90-chat-list').isVisible(),false);
 await page.getByText('typing…',{exact:true}).waitFor();
 assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
 await page.locator('#chat-text').fill('Synthetic hello');
 await page.waitForFunction(()=>document.querySelector('#chat-text').value==='Synthetic hello');
 await page.locator('[data-act="chat-send"]').click();
 await page.getByText('Synthetic hello',{exact:true}).waitFor();
 assert.ok(calls.some(p=>p.p_action==='chat_typing'&&p.p_data.typing===true));
 await page.locator('[data-act="chat-delete-menu:first"]').click();await page.getByRole('button',{name:'Delete for me',exact:true}).waitFor();assert.equal(await page.getByRole('button',{name:'Delete for everyone',exact:true}).count(),0);
 await page.getByRole('button',{name:'Delete for me',exact:true}).click();
 await page.getByText('Earlier message',{exact:true}).waitFor({state:'detached'});
 await page.locator('[data-act="chat-delete-menu:new"]').click();await page.getByRole('button',{name:'Delete for everyone',exact:true}).waitFor();await page.locator('#dialog [data-act="close-dialog"]').click();
 await page.screenshot({path:'/tmp/inlist-v90-chat-mobile.png'});
 await page.locator('[data-act="chat-back"]').click();await page.getByText('QA Nurse',{exact:true}).waitFor();
 assert.ok(calls.some(p=>p.p_action==='message_delete'&&p.p_data.mode==='me'));
 assert.deepEqual(errors,[]);
 console.log('PASS Chromium app entry: mobile More > Chat, staff search, separate thread, typing, actual composer, five-minute delete UI, back, no horizontal overflow.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exit(1)});
