import assert from 'node:assert/strict';
import fs from 'node:fs';
import {createRequire} from 'node:module';
import {renderScreen} from '../modules.js';
const require=createRequire(import.meta.url);
const {chromium}=require(process.env.PLAYWRIGHT_MODULE||'playwright-core');
const css=fs.readFileSync(new URL('../styles.css',import.meta.url),'utf8');
const employee={id:'E',role:'employee',name:'Synthetic Nurse',employee_code:'QA42',email:'a.very.long.synthetic.employee.email@example.invalid',phone:'Not added',designation:'Staff Nurse',department:'Nursing',branch_id:'B',manager_id:'M',enabled:true,developer_locked_fields:[]};
const s={org:'C',page:'profile',dataState:{},data:{me:employee,org:{name:'Synthetic Hospital and Surgical Care Centre',features:['profile']},members:[employee,{id:'M',name:'Synthetic Reporting Manager'}],branches:[{id:'B',name:'Main Branch'}],support_permissions:{whatsapp:false}}};
const browser=await chromium.launch({executablePath:process.env.CHROME_BIN||'/usr/bin/chromium',headless:true,args:['--no-sandbox','--disable-dev-shm-usage']});
try{
 for(const width of [320,375,390,430]){
  const p=await browser.newPage({viewport:{width,height:844},isMobile:true,hasTouch:true});
  globalThis.matchMedia=q=>({matches:q==='(max-width:760px) and (pointer:coarse)'});
  for(const on of [false,true]){
   s.data.support_permissions.whatsapp=on;
   const html=renderScreen(s);
   await p.setContent('<meta name="viewport" content="width=device-width, initial-scale=1"><style>'+css+'</style><main class="main">'+html+'</main>');
   const dims=await p.evaluate(()=>{const container=document.querySelector('.mobile-profile'),r=container.getBoundingClientRect(),children=[...container.children].map(el=>{const b=el.getBoundingClientRect();return {x:b.x,y:b.y,w:b.width,b:b.bottom};});return {w:r.width,x:r.x,children,viewport:innerWidth,scroll:document.documentElement.scrollWidth,columns:getComputedStyle(container).gridTemplateColumns};});
   assert(dims.viewport<=width+1,'viewport scaled by overflow '+JSON.stringify(dims));assert(dims.scroll<=dims.viewport+1,'horizontal overflow '+JSON.stringify(dims));assert.equal(dims.children.length,on?5:4);
   for(const [i,c] of dims.children.entries()){assert(Math.abs(c.w-dims.w)<2,'card width mismatch '+JSON.stringify(dims));assert(Math.abs(c.x-dims.x)<2);if(i>0)assert(c.y>=dims.children[i-1].b-1,'vertical overlap '+JSON.stringify(dims));}
   const links=p.locator('a[href^="https://wa.me/"]');assert.equal(await links.count(),on?1:0);
   if(on){assert.match(await links.innerText(),/WhatsApp/);const b=await links.boundingBox();assert(b.width<=dims.w&&b.x>=dims.x&&b.x+b.width<=dims.x+dims.w+1);}
  }
  await p.close();
 }
 globalThis.matchMedia=()=>({matches:false});s.data.support_permissions.whatsapp=true;const classic=renderScreen(s);assert.doesNotMatch(classic,/class="mobile-profile"/);assert.match(classic,/Developer support/);
 console.log('PASS V103 real profile markup and stylesheet at 320/375/390/430 mobile widths, WhatsApp ON/OFF, no column collapse, overflow, or overlap; desktop classic preserved.');
}finally{await browser.close();}
