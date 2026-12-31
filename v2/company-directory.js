import {E,btn,form,select,field,empty} from './ui.js';
import {avatarHtml} from './photos.js';
const ROOT='root', key=s=>s.org+':'+s.data?.me?.id;
const rpc=(api,s,op,data={})=>api.rpc('company_directory',{p_org:s.org,p_action:op,p_data:data});
const cache=s=>s.dataState.companyDirectory?.key===key(s)?s.dataState.companyDirectory:null;
const nodeId=r=>r.id||r.member_id;
const parentData=p=>p===ROOT?null:p;
const button=(label,op,css='')=>btn(label,'directory-'+op,css);
function displayName(r){return E(r.name||'Staff')}
function photo(r){return avatarHtml({image:r.image},r.name)}
function person(r,root=false,actions=''){
 return '<div class="directory-person'+(root?' directory-root':'')+'">'+photo(r)+'<div class="directory-person-details"><strong>'+displayName(r)+'</strong><b>'+E(r.designation|| (root?'Owner / Director':'Staff'))+'</b><span>'+E(r.department|| (root?'Management':'—'))+'</span></div>'+actions+'</div>';
}
const pageRows=(r,n)=>r.rows.slice(0,n);
async function children(s,api,c,parent,append=false){
 const existing=c.children[parent];if(existing?.loading)return;
 const prev=append?existing?.rows||[]:[];const entry={rows:prev,loading:true};c.children[parent]=entry;
 try{const d=await rpc(api,s,'children',{parent_id:parentData(parent),offset:prev.length});if(cache(s)!==c)return;
  if(parent===ROOT){c.root=d.root;c.people=d.people;c.owner=d.owner}
  entry.rows=[...prev,...pageRows(d,12)];entry.more=d.more;
 }catch(e){entry.error=e.message;}finally{entry.loading=false;}
}
export async function ensureCompanyDirectory(s,api,render){
 if(s.page!=='directory'||!s.org||!s.data?.me||cache(s))return;
 const c={key:key(s),children:{},expanded:new Set(),owner:s.data.me.role==='owner',query:'',searchRows:null,edit:false};s.dataState.companyDirectory=c;
 await children(s,api,c,ROOT);if(cache(s)===c&&s.page==='directory')render();
}
function branch(c,parent,depth=0){
 const e=c.children[parent];if(!e)return '';
 if(e.error)return '<p class="notice warning">'+E(e.error)+'</p>';
 const list=e.rows.map(r=>{
  const id=nodeId(r),open=c.expanded.has(id),toggle=button(String(r.children||0)+' staff '+(open?'⌄':'›'),'toggle:'+id,'directory-toggle');
  return '<div class="directory-node">'+person(r,false,toggle)+(open?'<div class="directory-branch">'+branch(c,id,depth+1)+(c.owner?button('+ Add under '+r.name,'add:'+id,'link directory-add'):'')+'</div>':'')+'</div>'
 }).join('');
 return list+(e.loading?'<p class="muted small">Loading…</p>':'')+(e.more?button('Load more','more:'+parent,'wide'):'');
}
export function renderCompanyDirectory(s){
 const c=cache(s),org=s.data.org,owner=s.data.me.role==='owner';
 const header='<div class="directory-heading"><div class="small muted">COMPANY / DIRECTORY</div><h1>Company Directory</h1><p class="subtitle">See who works under whom.</p></div><section class="directory-company"><div class="directory-logo">'+E((org.name||'IN').split(/\s+/).map(x=>x[0]).slice(0,2).join('').toUpperCase())+'</div><div><h2>'+E(org.name)+'</h2><span class="muted">Organization hierarchy</span></div><span class="directory-badge">'+(owner?'Owner view':'Staff view')+'</span></section>';
 if(!c)return '<div class="directory-wrap">'+header+'<p>Loading directory…</p></div>';
 const controls=owner?'<div class="directory-actions">'+button('＋ Add person','add:'+ROOT,'primary')+button(c.edit?'View hierarchy':'✎ Edit hierarchy','edit')+'</div>':'';
 const search='<div class="directory-search"><input id="directory-query" aria-label="Search directory" placeholder="Search name, employee ID or department" value="'+E(c.query||'')+'">'+button('Search','search')+(c.query?button('Clear','clear'):'')+'</div>';
 let body='';
 if(c.edit){const r=c.editRows||[];body='<p class="muted">Move or remove selected people. Inactive or hidden branches are listed for repair.</p>'+r.map(x=>'<div class="directory-edit-row">'+person(x,false,'')+'<div class="directory-edit-buttons">'+(!x.active?'<span class="pill">Inactive</span>':button('Move','move:'+x.id))+button('Remove','remove:'+x.id,'danger')+'</div></div>').join('')+(c.editMore?button('Load more','editmore'):'')+(!r.length&&!c.busy?empty('No selected people.'):'');}
 else if(c.searchRows){body=c.searchRows.map(r=>person(r)).join('')+(c.searchMore?button('Load more','searchmore'):'')+(!c.searchRows.length?empty('No selected people match.'): '');}
 else if(c.root)body='<div class="directory-caption"><strong>ORGANIZATION HIERARCHY</strong><span>'+E(c.people)+' people</span></div>'+person(c.root,true,'<span class="directory-badge">Owner</span>')+'<div class="directory-branch">'+branch(c,ROOT)+'</div>';
 else body=branch(c,ROOT);
 return '<div class="directory-wrap">'+header+controls+search+(c.busy?'<p class="muted">Loading…</p>':'')+body+button('Refresh','refresh','directory-refresh')+'<p class="directory-note">Only people selected by Owner appear here.<br>Display hierarchy does not change reporting or approvals.</p></div>';
}
async function listFor(s,api,c,editing,append=false){
 const name=editing?'editRows':'searchRows',more=editing?'editMore':'searchMore',n=editing?30:12,prev=append?c[name]||[]:[];
 c.busy=true;
 try{const d=await rpc(api,s,editing?'edit':'search',{q:c.query,offset:prev.length});if(cache(s)===c){c[name]=[...prev,...pageRows(d,n)];c[more]=d.more}}
 finally{c.busy=false}
}
async function pickModal(s,h,c,mode,rowOrParent){
 const {api,modal,render}=h;const stage=mode==='add'?'candidates':'parents';
 const chosen=mode==='move'?rowOrParent:null;
 const target=mode==='add'?rowOrParent:null;
 const oid=s.org,uid=s.data.me.id;let q='',offset=0,results=[],more=false;
 const safe=()=>s.org===oid&&s.data?.me?.id===uid&&s.page==='directory'&&cache(s)===c;
 const refreshList=async(append=false)=>{if(!safe())throw Error('Workspace changed');const r=await rpc(api,s,stage,{q,offset:append?offset:0,member_id:chosen?.id});if(!safe())throw Error('Workspace changed');results=append?[...results,...pageRows(r,30)]:pageRows(r,30);offset=results.length;more=r.more;};
 await refreshList();
 function draw(){
  const opts=results.map(x=>[x.id,x.name+' · '+x.employee_code+' · '+(x.department||'—')]);
  if(mode==='move')opts.unshift([ROOT,'Directly under Owner']);
  const selectHtml='<label>Choose '+(mode==='add'?'staff':'new parent')+'<select name="target" required><option value="">Select…</option>'+opts.map(([id,t])=>'<option value="'+E(id)+'">'+E(t)+'</option>').join('')+'</select></label>';
  modal(mode==='add'?'Add person':'Move '+chosen.name,form('<div class="directory-search"><input id="directory-picker-query" placeholder="Search name or Employee ID" value="'+E(q)+'"><button type="button" class="btn" id="directory-picker-search">Search</button></div>'+selectHtml+(more?'<button type="button" class="btn" id="directory-picker-more">Load more</button>':'')+'<p class="small muted">Only the display hierarchy changes.</p>',mode==='add'?'Add to directory':'Move person'),async v=>{
    if(!safe()||!v.target)throw Error('Select a person');
    await rpc(api,s,mode,mode==='add'?{member_id:v.target,parent_id:parentData(target)}:{member_id:chosen.id,parent_id:parentData(v.target),expected_updated_at:chosen.updated_at});delete s.dataState.companyDirectory;
  });
  const refresh=async(append)=>{try{if(!append)q=document.querySelector('#directory-picker-query').value.trim();await refreshList(append);draw()}catch(e){h.toast?.(e.message,true);}};
  document.querySelector('#directory-picker-search').onclick=()=>refresh(false);
  const b=document.querySelector('#directory-picker-more');if(b)b.onclick=()=>refresh(true);
 }
 draw();
}
export async function companyDirectoryAction(act,s,h){
 if(!act.startsWith('directory-'))return false;
 const {api,render,modal}=h,c=cache(s);if(!c||s.page!=='directory')return true;
 const [cmd,id]=act.slice(10).split(':');
 if(cmd==='refresh'){delete s.dataState.companyDirectory;render();return true}
 if(cmd==='toggle'){if(c.expanded.has(id))c.expanded.delete(id);else{c.expanded.add(id);await children(s,api,c,id);}render();return true}
 if(cmd==='more'){await children(s,api,c,id,true);render();return true}
 if(cmd==='edit'&&c.owner){c.edit=!c.edit;c.query='';c.searchRows=null;if(c.edit)await listFor(s,api,c,true);render();return true}
 if(cmd==='search'||cmd==='clear'||cmd==='searchmore'||cmd==='editmore'){
  if(cmd==='clear')c.query='';else if(cmd==='search')c.query=(document.querySelector('#directory-query')?.value||'').trim();
  if(!c.query&&!c.edit){c.searchRows=null;render();return true}
  await listFor(s,api,c,c.edit,cmd==='searchmore'||cmd==='editmore');render();return true
 }
 if(!c.owner)throw Error('Owner permission required');
 if(cmd==='add'){await pickModal(s,h,c,'add',id);return true}
 const row=c.editRows?.find(x=>x.id===id);if(!row)throw Error('Refresh the hierarchy');
 if(cmd==='move'){await pickModal(s,h,c,'move',row);return true}
 if(cmd==='remove'){modal('Remove '+row.name,form('<p>Remove only this directory placement? Staff account, roster, attendance and approval routing stay unchanged. Reassign any direct team first.</p>','Remove'),async()=>{await rpc(api,s,'remove',{member_id:id,expected_updated_at:row.updated_at});delete s.dataState.companyDirectory});return true}
 return true;
}
