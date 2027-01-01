import assert from 'node:assert/strict';
import fs from 'node:fs';
import {createRequire} from 'node:module';
import {dashboardStats} from '../dashboard.js';
const {chromium}=createRequire(import.meta.url)(process.env.PLAYWRIGHT_MODULE||'playwright-core');
const css=fs.readFileSync(new URL('../styles.css',import.meta.url),'utf8');
const o={date:'2027-01-01',allowed:['active','inactive','checked_in','checked_out','leave','late'],active:55,inactive:1,checked_in:20,checked_out:10,leave:2,late:3,upcoming:{enabled:true,count:13,start_at:'2027-01-01T20:00:00+05:30'}};
const browser=await chromium.launch({executablePath:process.env.CHROME_BIN||'/usr/bin/chromium',headless:true,args:['--no-sandbox','--disable-dev-shm-usage']});
try {
 for(const width of [320,390,1280]){
  const p=await browser.newPage({viewport:{width,height:844}});
  await p.setContent('<meta name="viewport" content="width=device-width, initial-scale=1"><style>'+css+'</style><main class="main"><div class="grid">'+dashboardStats(o)+'</div></main>');
  const card=p.locator('.upcoming-staff-metric');assert.equal(await card.count(),1);
  assert.equal(await card.evaluate(e=>getComputedStyle(e).backgroundColor),'rgb(242, 243, 245)');
  assert.equal(await card.evaluate(e=>e.previousElementSibling.dataset.act),'dashboard-list:late');
  assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1));assert.match(await card.innerText(),/13/);
  await p.close();
 }
 console.log('PASS V104 actual grey Owner dashboard card on 320/390 mobile and 1280 desktop; after Late, no overflow');
}finally{await browser.close();}
