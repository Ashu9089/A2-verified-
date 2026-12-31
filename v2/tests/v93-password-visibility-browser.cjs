const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {chromium}=require(process.env.PLAYWRIGHT_MODULE||'playwright-core');
const root=path.resolve(__dirname,'..'),fake='SyntheticTest123!';
(async()=>{
 const exe=process.env.CHROME_BIN||await require(process.env.SPARTICUZ_MODULE||'@sparticuz/chromium').executablePath();
 const browser=await chromium.launch({executablePath:exe,headless:true,args:['--no-sandbox','--disable-dev-shm-usage']});
 try{for(const mobile of [true,false]){
 const page=await browser.newPage({viewport:{width:mobile?390:1280,height:mobile?844:900},isMobile:mobile,hasTouch:mobile,serviceWorkers:'block'});const errors=[];page.on('pageerror',e=>errors.push(e.message));let requests=[];
 await page.route('http://mock.invalid/**',async route=>{const url=new URL(route.request().url()),f=path.join(root,url.pathname==='/'?'index.html':url.pathname);if(!f.startsWith(root)||!fs.existsSync(f)||!fs.statSync(f).isFile())return route.fulfill({status:404,body:'Not found'});const mime={'.html':'text/html','.js':'application/javascript','.css':'text/css','.webmanifest':'application/manifest+json','.png':'image/png'}[path.extname(f)]||'application/octet-stream';await route.fulfill({status:200,contentType:mime,body:fs.readFileSync(f)});});
 await page.route('https://zfijctlfwdmtpftysore.supabase.co/**',async route=>{
 const req=route.request(),url=req.url(),d=req.postDataJSON()||{};requests.push({url,d});let r={ok:true};
 if(url.includes('/auth/v1/verify'))r={access_token:'recovery-fixture',expires_in:3600};
 if(url.includes('/auth/v1/user'))assert.equal(d.password,fake);
 await route.fulfill({status:200,headers:{'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'*'},contentType:'application/json',body:JSON.stringify(r)});});
 await page.goto('http://mock.invalid/');
 let input=page.locator('[name=password]'),eye=page.locator('.password-toggle');
 assert.equal(await input.getAttribute('type'),'password');assert.equal(await eye.getAttribute('aria-pressed'),'false');await input.fill(fake);const before=await page.evaluate(()=>history.length);
 await eye.click();assert.equal(await input.getAttribute('type'),'text');assert.equal(await input.inputValue(),fake);assert.equal(await eye.getAttribute('aria-label'),'Hide password');
 assert.equal(requests.length,0);assert.equal(await page.evaluate(()=>history.length),before);
 assert.equal(await page.evaluate(()=>JSON.stringify(history.state).includes('SyntheticTest123!')),false);
 await eye.click();assert.equal(await input.getAttribute('type'),'password');assert.equal(await input.inputValue(),fake);
 // Register: each eye independently masks its own field, both values unchanged.
 await page.getByRole('button',{name:'Create account'}).click();await page.locator('[name=confirm]').waitFor();
 await page.locator('[name=password]').fill(fake);await page.locator('[name=confirm]').fill(fake);await page.getByRole('button',{name:'Show create password'}).click();
 assert.equal(await page.locator('[name=password]').getAttribute('type'),'text');assert.equal(await page.locator('[name=confirm]').getAttribute('type'),'password');
 await page.getByRole('button',{name:'Show confirm password'}).click();assert.equal(await page.locator('[name=confirm]').inputValue(),fake);
 await page.getByRole('button',{name:'Back to sign in'}).click();assert.equal(await page.locator('[name=password]').getAttribute('type'),'password');assert.equal(await page.locator('[name=password]').inputValue(),'');
 // Forgot-password: actual recovery UI path with mocked OTP and password update.
 await page.getByRole('button',{name:'Forgot password?'}).click();await page.locator('[name=email]').fill('synthetic@example.invalid');await page.getByRole('button',{name:'Send recovery code'}).click();
 await page.locator('[name=code]').fill('123456');await page.getByRole('button',{name:'Verify recovery code'}).click();
 await page.getByRole('heading',{name:'Create new password'}).waitFor();await page.locator('[name=password]').fill(fake);await page.locator('[name=confirm]').fill(fake);
 await page.getByRole('button',{name:'Show new password'}).click();await page.getByRole('button',{name:'Show confirm password'}).click();
 assert.equal(await page.locator('[name=password]').getAttribute('type'),'text');assert.equal(await page.locator('[name=password]').inputValue(),fake);
 await page.getByRole('button',{name:'Update password'}).click();await page.getByRole('heading',{name:'Welcome back'}).waitFor();
 assert.equal(await page.locator('[name=password]').getAttribute('type'),'password');assert.equal(await page.locator('[name=password]').inputValue(),'');
 assert.ok(requests.some(r=>r.url.includes('/auth/v1/user')&&r.d.password===fake));
 assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
 await page.screenshot({path:mobile?'/tmp/inlist-v93-mobile.png':'/tmp/inlist-v93-desktop.png'});
 assert.deepEqual(errors,[]);await page.close();
 }
 console.log('PASS V93 mobile and desktop login, independent signup/reset eyes, preserved input value, no toggle network requests or history secrets, recovery submit and default masking.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exit(1)});
