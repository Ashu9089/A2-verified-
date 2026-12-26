import {E,btn,form,empty} from './ui.js';
const PHOTO_MAX_BYTES=150000,SOURCE_MAX_BYTES=25*1024*1024;
const pixels=kind=>kind==='company'?512:384;
export const photoUrl=record=>record?.image&&record.image.length<=200000&&/^[A-Za-z0-9+/]+={0,2}$/.test(record.image)?'data:image/jpeg;base64,'+record.image:'';
export function avatarHtml(record,name,kind='staff'){
 const url=photoUrl(record),initials=String(name||'IN').trim().slice(0,2).toUpperCase();
 return url?'<img class="inlist-profile-avatar '+(kind==='company'?'company-logo':'')+'" src="'+E(url)+'" alt="'+E(kind==='company'?'Company logo':'Profile photo')+'" width="72" height="72" decoding="async">':'<span class="inlist-profile-avatar profile-initials '+(kind==='company'?'company-logo':'')+'">'+E(initials)+'</span>';
}
const rpc=(api,oid,action,kind,mid,extra={})=>api.rpc('profile_photo',{p_org:oid,p_action:action,p_data:{kind,...(kind==='staff'?{member_id:mid}:{}),...extra}});
export function profilePhotoRecord(s,kind){const cache=s.dataState.profilePics;return cache?.key===s.org+':'+s.data?.me?.id?cache[kind]:null}
export async function ensureProfilePhotos(s,api,render){
 if(s.page!=='profile'||!s.org||!s.data?.me)return;
 const oid=s.org,mid=s.data.me.id,key=oid+':'+mid;
 const prev=s.dataState.profilePics;if(prev?.key===key&&(prev.loading||Date.now()-prev.loadedAt<60000))return;
 const cache={key,loading:true,staff:prev?.key===key?prev.staff:null,company:prev?.key===key?prev.company:null};s.dataState.profilePics=cache;
 const result=await Promise.allSettled([rpc(api,oid,'get','staff',mid),rpc(api,oid,'get','company')]);
 if(s.dataState.profilePics!==cache||s.org!==oid||s.data?.me?.id!==mid)return;
 cache.loading=false;cache.loadedAt=Date.now();cache.staff=result[0].status==='fulfilled'?result[0].value:null;cache.company=result[1].status==='fulfilled'?result[1].value:null;
 if(s.page==='profile'&&JSON.stringify([prev?.staff,prev?.company])!==JSON.stringify([cache.staff,cache.company]))render();
}
// Crop staff portraits to a square; fit company logos into a white square.
// Canvas re-encoding strips original camera metadata; only the resized JPEG is sent.
export function photoGeometry(w,h,size,kind){
 if(!(w>0&&h>0)||w*h>50000000)throw Error('Image is too large to process. Choose a smaller image.');
 const scale=kind==='company'?Math.min(size/w,size/h):Math.max(size/w,size/h),dw=w*scale,dh=h*scale;
 return {x:(size-dw)/2,y:(size-dh)/2,w:dw,h:dh};
}
async function imageSource(file){
 if(globalThis.createImageBitmap){try{const image=await createImageBitmap(file,{imageOrientation:'from-image'});return {image,w:image.width,h:image.height,dispose:()=>image.close()}}catch{}}
 const href=URL.createObjectURL(file);
 try{const image=await new Promise((ok,fail)=>{const im=new Image();im.onload=()=>ok(im);im.onerror=()=>fail(Error('Cannot read this image. Choose a JPG, PNG or WebP from your gallery.'));im.src=href;});return {image,w:image.naturalWidth,h:image.naturalHeight,dispose:()=>URL.revokeObjectURL(href)}}catch(e){URL.revokeObjectURL(href);throw e}
}
export async function resizePhoto(file,kind){
 if(!file?.size||file.size>SOURCE_MAX_BYTES)throw Error('Choose an image from your gallery (up to 25 MB).');
 if(file.type&&!file.type.startsWith('image/'))throw Error('Choose an image file.');
 const src=await imageSource(file);
 const size=pixels(kind);
 try{
  const c=document.createElement('canvas');c.width=size;c.height=size;const ctx=c.getContext('2d',{alpha:false});if(!ctx)throw Error('Image processing is unavailable on this browser.');
  const b=photoGeometry(src.w,src.h,size,kind);ctx.fillStyle='#fff';ctx.fillRect(0,0,size,size);ctx.imageSmoothingEnabled=true;ctx.imageSmoothingQuality='high';ctx.drawImage(src.image,b.x,b.y,b.w,b.h);
  for(const quality of [.88,.78,.68,.55,.42,.3]){const uri=c.toDataURL('image/jpeg',quality);if(!uri.startsWith('data:image/jpeg;base64,'))throw Error('JPEG export is unavailable.');const image=uri.split(',')[1],bytes=Math.floor(image.length*3/4)-(image.endsWith('==')?2:image.endsWith('=')?1:0);if(bytes<=PHOTO_MAX_BYTES)return {image,bytes,size};}
  throw Error('Unable to compress photo under 150 KB. Choose a simpler picture.');
 }finally{src.dispose()}
}
const photoRef=(kind,oid,mid)=>kind+':'+oid+(kind==='staff'?':'+mid:'');
const fullImage=(r)=>photoUrl(r)?'<img class="profile-photo-view" src="'+E(photoUrl(r))+'" alt="'+E(r.kind==='company'?'Company logo':'Employee profile photo')+'" width="'+pixels(r.kind)+'" height="'+pixels(r.kind)+'" decoding="async">':'<div class="photo-placeholder">'+avatarHtml(null,r.name,r.kind)+'<p>No photo uploaded</p></div>';
export async function photoAction(action,s,{api,modal}){
 const [cmd,kind,oid,mid]=action.split(':');
 if(!['photo-view','photo-remove','photo-grant','photo-lock'].includes(cmd))return false;
 if(!['staff','company'].includes(kind)||!oid||kind==='staff'&&!mid)throw Error('Select a profile first.');
 const ref=photoRef(kind,oid,mid),record=await rpc(api,oid,'get',kind,mid),invalidate=()=>{delete s.dataState.profilePics};
 if(cmd!=='photo-view'){
  if(!record.can_manage)throw Error('Photo management permission required.');
  const op=cmd.slice(6),text=op==='remove'?'Remove the current image? Staff will remain locked until a company manager or Developer permits another upload.':op==='grant'?'Allow this staff member to upload or replace the photo once? It locks again automatically after saving.':'Block another self-upload until permission is granted again?';
  modal(op==='remove'?'Remove profile image':op==='grant'?'Allow one photo change':'Lock photo changes',form('<div class="notice warning">'+E(kind==='company'&&op==='remove'?'Remove this company logo? An authorized company owner or Developer can upload a replacement.':text)+'</div><p>'+E(record.name)+'</p>',op==='remove'?'Remove':op==='grant'?'Allow one upload':'Lock'),async()=>{await rpc(api,oid,op,kind,mid);invalidate()});return true;
 }
 const managerControls=record.can_manage?'<div class="photo-controls"><h3>Company / Developer controls</h3><div class="row">'+(record.has_photo?btn('Remove photo','photo-remove:'+ref,'danger'):'')+(kind==='staff'?(record.self_allowed?btn('Lock staff upload','photo-lock:'+ref):btn('Allow one photo change','photo-grant:'+ref,'primary')):'')+'</div></div>':'';
 const lockNote=kind==='staff'?'<div class="notice '+(record.locked?'warning':'')+'">'+(record.locked?'🔒 Employee upload locked. Only an authorized company manager or Developer can replace it or allow one more upload.':'One employee upload is available. It locks after saving.')+'</div>':'<div class="notice">Company logo can be changed by the company Owner or an authorized Developer.</div>';
 const current='<div class="photo-view-wrap" id="photo-preview">'+fullImage(record)+'</div><p class="small muted" id="photo-size">'+(record.has_photo?record.pixels+' × '+record.pixels+' px · '+Math.ceil(record.size_bytes/1024)+' KB':'')+'</p>'+lockNote;
 const title=(kind==='company'?'Company logo':'Profile photo')+' · '+record.name;
 if(!record.can_upload){modal(title,current+managerControls);return true}
 let selected=null,promise=null,generation=0;
 const body=current+'<label class="photo-gallery"><strong>Choose from gallery</strong><input id="profile-photo-input" name="photo_file" type="file" accept="image/*" required><small>Automatically '+(kind==='company'?'fits to 512 × 512':'crops to 384 × 384')+' pixels and compresses to 150 KB or less. Preview before saving.</small></label>'+managerControls;
 modal(title,form(body,record.has_photo?'Save replacement':'Upload photo'),async v=>{
  const file=v.photo_file;if(!file?.size)throw Error('Choose a photo first.');
  const payload=selected&&selected.file===file?selected.result:await (promise?.file===file?promise.job:resizePhoto(file,kind));
  await rpc(api,oid,record.can_manage?'replace':'upload',kind,mid,{image:payload.image});invalidate();
 });
 const input=document.querySelector('#profile-photo-input');
 if(input)input.onchange=async()=>{const file=input.files?.[0],version=++generation;selected=null;promise=null;if(!file)return;
  const job=resizePhoto(file,kind);promise={file,job};
  const sizeNode=document.querySelector('#photo-size');if(sizeNode)sizeNode.textContent='Preparing image…';
  try{const result=await job;if(generation!==version||!input.isConnected)return;selected={file,result};const preview=document.querySelector('#photo-preview');if(preview)preview.innerHTML=fullImage({...record,image:result.image,kind});const label=document.querySelector('#photo-size');if(label)label.textContent=result.size+' × '+result.size+' px · '+Math.ceil(result.bytes/1024)+' KB · ready to save';}
  catch(e){if(generation===version&&input.isConnected){input.value='';if(sizeNode)sizeNode.textContent=e.message;}}
 };
 return true;
}
