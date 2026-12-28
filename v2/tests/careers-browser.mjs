// Local-only browser test: all API requests intercepted; no real submissions.
import {createRequire} from 'node:module';
const {chromium}=createRequire(import.meta.url)('playwright');
import assert from 'node:assert/strict';
const base=process.env.TEST_BASE||'http://127.0.0.1:8765';
const browser=await chromium.launch({executablePath:process.env.CHROMIUM||'/usr/bin/chromium',headless:true,args:['--no-sandbox']});
try{
 const page=await browser.newPage({viewport:{width:390,height:844},isMobile:true,hasTouch:true,deviceScaleFactor:1});
 let calls=[];let errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.route('**/rest/v1/rpc/inlist_v2_careers_public',async route=>{
  const p=route.request().postDataJSON();calls.push(p);assert.equal(route.request().headers()['authorization'],undefined);
  await route.fulfill({status:200,contentType:'application/json',headers:{'access-control-allow-origin':'*'},body:JSON.stringify(p.p_action==='get'?{title:'Staff Nurse',company:'Synthetic Hospital',department:'Nursing',branch:'ICU',openings:2,last_date:'2027-01-15',description:'Provide safe care on rostered shifts.',qualification:'Nursing qualification'}:{accepted:true})});
 });
 await page.goto(base+'/jobs/#0123456789abcdef');await page.getByRole('heading',{name:'Staff Nurse'}).waitFor();
 assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth),true);
 await page.getByLabel('Full name').fill('Synthetic Applicant');
 await page.getByLabel('Email address').fill('test@example.invalid');
 await page.getByLabel('Mobile number').fill('9876543210');
 await page.getByLabel('Qualification / relevant experience').fill('Synthetic training');
 await page.locator('input[type=file]').setInputFiles({name:'sample.pdf',mimeType:'application/pdf',buffer:Buffer.from('%PDF-1.4\n%%EOF')});
 await page.getByText('I consent to sharing').click();
 await page.screenshot({path:'/tmp/inlist-v53-careers-mobile.png',fullPage:true});
 await page.getByRole('button',{name:'Submit application'}).click();
 await page.getByRole('heading',{name:'Thank you for applying'}).waitFor();
 assert.equal(calls.filter(x=>x.p_action==='apply').length,1);assert.equal(calls.at(-1).p_data.consent,true);
 assert.equal(errors.length,0);assert.equal(calls.at(-1).p_data.cv_b64,Buffer.from('%PDF-1.4\n%%EOF').toString('base64'));
 console.log('PASS Chromium mobile 390px: no overflow, no session, public form incl CV & consent and success state via mocked API only');
}finally{await browser.close();}
