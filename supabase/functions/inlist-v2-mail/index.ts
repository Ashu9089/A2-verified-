import { buildMailMessage, type WorkflowJob } from "./email.ts";
const json=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{"content-type":"application/json","cache-control":"no-store"}});
const enc=new TextEncoder(), dec=new TextDecoder();
const b64=(s:string)=>{const bytes=enc.encode(s);return btoa(Array.from(bytes,b=>String.fromCharCode(b)).join(""));};
class WorkflowPermissionDenied extends Error {}
class SmtpError extends Error { constructor(public code:number){super("SMTP response "+code);} }
class Smtp {
 conn:Deno.TlsConn|null=null; buf=""; uncertain=false;
 async wait<T>(p:Promise<T>):Promise<T>{let timer:number|undefined;try{return await Promise.race([p,new Promise<T>((_,reject)=>{timer=setTimeout(()=>reject(new Error("SMTP timeout")),6000)})]);}finally{clearTimeout(timer)}}
 async open(user:string,password:string){this.conn=await this.wait(Deno.connectTls({hostname:"smtp-relay.brevo.com",port:465}));await this.expect([220]);await this.send("EHLO app.in-list.in",[250]);await this.send("AUTH LOGIN",[334]);await this.send(b64(user),[334]);await this.send(b64(password),[235]);}
 async line(){while(!this.buf.includes("\r\n")){const arr=new Uint8Array(4096),n=await this.wait(this.conn!.read(arr));if(!n)throw new Error("SMTP closed");this.buf+=dec.decode(arr.subarray(0,n));if(this.buf.length>65536)throw new Error("SMTP response too long");}const end=this.buf.indexOf("\r\n"),line=this.buf.slice(0,end);this.buf=this.buf.slice(end+2);return line;}
 async expect(codes:number[]){let line=await this.line();while(/^\d{3}-/.test(line))line=await this.line();const code=Number(line.slice(0,3));if(!codes.includes(code))throw new SmtpError(code);}
 async write(s:string){const bytes=enc.encode(s);let offset=0;while(offset<bytes.length){offset+=await this.wait(this.conn!.write(bytes.subarray(offset)));}}
 async send(line:string,codes:number[]){await this.write(line+"\r\n");await this.expect(codes);}
 async mail(user:string,job:WorkflowJob,allowed:()=>Promise<boolean>){
  if(!await allowed())throw new WorkflowPermissionDenied("Developer workflow email disabled");
  if(!/^[^\s<>\r\n@]+@[^\s<>\r\n@]+\.[^\s<>\r\n@]+$/.test(job.recipient))throw new SmtpError(550);
  this.uncertain=false;
  await this.send("MAIL FROM:<"+user+">",[250]);await this.send("RCPT TO:<"+job.recipient+">",[250,251]);await this.send("DATA",[354]);
  const message=buildMailMessage(user,job);
  if(!await allowed())throw new WorkflowPermissionDenied("Developer workflow email disabled");
  this.uncertain=true;await this.write(message);try{await this.expect([250]);}catch(e){if(e instanceof SmtpError)this.uncertain=false;throw e}this.uncertain=false;
 }
 close(){try{this.conn?.close()}catch{}this.conn=null}
}
Deno.serve(async(req:Request)=>{
 if(req.method!=="POST")return json({error:"POST required"},405);
 const url=Deno.env.get("SUPABASE_URL"),key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),secret=req.headers.get("x-inlist-mail-key")||"";
 if(!url||!key||secret.length!==64)return json({error:"Unauthorized"},401);
 const headers={apikey:key,Authorization:"Bearer "+key,"Content-Type":"application/json"};
 async function rpc(name:string,body:unknown){const r=await fetch(url+"/rest/v1/rpc/"+name,{method:"POST",headers,body:JSON.stringify(body),signal:AbortSignal.timeout(8000)});if(!r.ok)throw new Error("Queue RPC unavailable");return await r.json()}
 try{if(await rpc("inlist_v2_mail_authorize",{p_key:secret})!==true)return json({error:"Unauthorized"},401)}catch{return json({error:"Authorization unavailable"},503)}
 const user=Deno.env.get("INLIST_BREVO_SMTP_USER")?.trim(),password=Deno.env.get("INLIST_BREVO_SMTP_KEY")?.trim();
 const sender="no-reply@in-list.in";
 if(!user||!password)return json({error:"Brevo SMTP credentials not configured"},503);
 if(!/^[^\s<>\r\n@]+@smtp-brevo\.com$/i.test(user))return json({error:"Brevo SMTP login invalid"},503);
 const smtp=new Smtp();let sent=0,failed=0,claimed=0;
 try{
  // An idle cron run must not authenticate to Brevo or consume a connection.
  let opened=false;
  for(let i=0;i<5;i++){
   const jobs=await rpc("inlist_v2_mail_claim",{p_limit:1});if(!jobs.length)break;
   const job=jobs[0];claimed++;
   try{if(!opened){await smtp.open(user,password);opened=true;}await smtp.mail(sender,job,async()=>await rpc("inlist_v2_mail_allowed",{p_id:job.id,p_lease:job.lease_id})===true)}
   catch(e){if(e instanceof WorkflowPermissionDenied){await rpc("inlist_v2_mail_finish",{p_id:job.id,p_lease:job.lease_id,p_status:"failed",p_error:"Not sent: developer workflow email disabled or recipient inactive"});failed++;break;}const retry=!smtp.uncertain&&(e instanceof SmtpError?e.code>=400&&e.code<500:true);await rpc("inlist_v2_mail_finish",{p_id:job.id,p_lease:job.lease_id,p_status:retry?"pending":"failed",p_error:smtp.uncertain?"Delivery outcome unknown; verify mailbox":e instanceof SmtpError?"SMTP "+e.code:"SMTP connection failed"});failed++;break;}
   if(await rpc("inlist_v2_mail_finish",{p_id:job.id,p_lease:job.lease_id,p_status:"sent"})!==true)throw new Error("Queue confirmation failed");
   sent++;
  }
  return json({claimed,sent,failed});
 }catch{return json({error:"SMTP or queue unavailable",claimed,sent,failed},503)}finally{smtp.close()}
});

