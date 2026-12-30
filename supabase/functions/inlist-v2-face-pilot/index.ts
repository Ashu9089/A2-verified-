// IN-LIST Edge relay: authenticates, claims one server-issued session, calls the
// private model service, finalizes with the service role locally. No Supabase
// service key/user JWT is passed to the model server.
const origins=new Set(["https://app.in-list.in","https://ashu9089.github.io"]);
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
Deno.serve(async(req:Request)=>{
 const origin=req.headers.get("origin")||"";
 const headers={"Access-Control-Allow-Origin":origins.has(origin)?origin:"null","Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info","Access-Control-Allow-Methods":"POST, OPTIONS","Content-Type":"application/json","Cache-Control":"no-store","Vary":"Origin"};
 const send=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers});
 if(!origins.has(origin))return send({error:"Origin denied"},403);
 if(req.method==="OPTIONS")return new Response(null,{status:204,headers});
 if(req.method!=="POST")return send({error:"POST required"},405);
 const token=req.headers.get("authorization")||"";let target=Deno.env.get("INLIST_FACE_PILOT_URL"),secret=Deno.env.get("INLIST_FACE_RELAY_SECRET");
 const base=Deno.env.get("SUPABASE_URL"),admin=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),anon=Deno.env.get("SUPABASE_ANON_KEY");
 if(!token.startsWith("Bearer ")||token.length>4096)return send({error:"Sign in required"},401);
 if(!base||!admin||!anon)return send({error:"Face pilot not configured"},503);
 if(!target||!secret){try{
  const r=await fetch(base+"/rest/v1/rpc/inlist_v2_face_pilot_relay_config",{method:"POST",headers:{"apikey":admin,"Authorization":"Bearer "+admin,"Content-Type":"application/json"},body:"{}",signal:AbortSignal.timeout(5000)});
  if(!r.ok)return send({error:"Face pilot not configured"},503);
  const config=await r.json();target=config.url;secret=config.secret;
 }catch{return send({error:"Face pilot not configured"},503);}}
 if(typeof target!=="string"||typeof secret!=="string"||secret.length<40)return send({error:"Face pilot not configured"},503);
 let service:URL;try{service=new URL(target);if(service.protocol!=="https:"||service.username||service.password||service.search||service.hash)throw Error()}catch{return send({error:"Face pilot configuration invalid"},503)}
 let user="",attempt="",claimed=false;
 async function rpc(action:string,data:Record<string,unknown>={}){
  const r=await fetch(base+"/rest/v1/rpc/inlist_v2_face_pilot_service",{method:"POST",headers:{"apikey":admin!,"Authorization":"Bearer "+admin,"Content-Type":"application/json"},body:JSON.stringify({p_action:action,p_attempt:attempt,p_user:user,p_data:data}),signal:AbortSignal.timeout(8000)});
  if(!r.ok)throw Error("Permission/scan session unavailable");
  return r.json();
 }
 try{
 const reader=req.body?.getReader();if(!reader)return send({error:"Empty scan"},400);
 let total=0;const chunks:Uint8Array[]=[];
 while(true){const x=await reader.read();if(x.done)break;total+=x.value.byteLength;if(total>1250000){await reader.cancel();return send({error:"Camera payload too large"},413)}chunks.push(x.value);}
 const payload=new Uint8Array(total);let offset=0;for(const c of chunks){payload.set(c,offset);offset+=c.byteLength}
 const body=JSON.parse(new TextDecoder().decode(payload));
 if(!body||typeof body!=="object"||!uuid.test(body.attempt_id||"")||Object.keys(body).some(k=>!["attempt_id","frames"].includes(k))||!Array.isArray(body.frames)||body.frames.length!==5||!body.frames.every((f:unknown)=>typeof f==="string"&&f.length<=240000))return send({error:"Invalid camera scan"},400);
 attempt=body.attempt_id;
 const auth=await fetch(base+"/auth/v1/user",{headers:{"apikey":anon,"Authorization":token},signal:AbortSignal.timeout(8000)});
 if(!auth.ok)return send({error:"Sign in again"},401);
 const person=await auth.json();if(!uuid.test(person.id||"")||!person.email_confirmed_at)return send({error:"Verified sign in required"},403);
 user=person.id;
 const claim=await rpc("claim");claimed=true;
 // Server-issued org, employee, operation and challenge, never taken from client.
 const resp=await fetch(new URL("/v1/scan",service),{method:"POST",headers:{"x-inlist-face-relay":secret,"Content-Type":"application/json"},body:JSON.stringify({org_id:claim.org_id,member_id:claim.member_id,operation:claim.operation,challenge:claim.challenge,ciphertext:claim.ciphertext??null,frames:body.frames}),redirect:"error",signal:AbortSignal.timeout(50000)});
 if(!resp.ok)throw Error("AI model unavailable");
 const result=await resp.json();if(result.pilot_only!==true||typeof result.passed!=="boolean")throw Error("Invalid model result");
 const final:Record<string,unknown>={passed:result.passed};
 if(claim.operation==="enroll"&&result.passed){if(typeof result.ciphertext!=="string"||result.ciphertext.length>4000||result.model_version!=="yunet-2023mar/sface-2021dec/anti-spoof-mn3")throw Error("Invalid encrypted template");final.ciphertext=result.ciphertext;final.model_version=result.model_version}
 const done=await rpc("finish",final);claimed=false;
 return send({ok:done.ok===true,pilot_only:true,attendance_recorded:false,message:done.ok===true?"Pilot check passed":"Face or liveness verification not accepted"});
 }catch{
 if(claimed){try{await rpc("finish",{passed:false})}catch{/* session consumed or expired */}}
 return send({error:"Pilot verifier unavailable, denied or expired. Use another attendance method."},503);
 }
});
