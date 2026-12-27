import {E,fmt} from './ui.js';
import {drawQR} from './qr.js';
export const ID_CARD_ORIGIN='https://app.in-list.in/id-card.html';
export const validCardToken=t=>typeof t==='string'&&/^[0-9a-f]{64}$/.test(t);
export const cardShareUrl=t=>validCardToken(t)?ID_CARD_ORIGIN+'#'+t:'';
export const cardTokenFromHash=h=>validCardToken(String(h||'').replace(/^#/,''))?String(h).replace(/^#/,''):'';
const imgUrl=x=>typeof x==='string'&&x.length<=200000&&/^[A-Za-z0-9+/]+={0,2}$/.test(x)?'data:image/jpeg;base64,'+x:'';
const initials=x=>String(x||'IN').trim().split(/\s+/).slice(0,2).map(s=>s[0]||'').join('').toUpperCase();
const accent=x=>/^#[0-9a-fA-F]{6}$/.test(x||'')?x:'#8e182b';
const dateLabel=s=>!s?'':new Intl.DateTimeFormat('en-IN',{day:'2-digit',month:'short',year:'numeric',timeZone:'Asia/Kolkata'}).format(new Date(s+'T12:00:00+05:30'));
const photo=(image,label,kind)=>imgUrl(image)?'<img class="idc-'+kind+'" src="'+E(imgUrl(image))+'" alt="'+E(label)+'" decoding="async">':'<div class="idc-'+kind+' idc-placeholder" aria-label="'+E(label)+'">'+E(initials(label))+'</div>';
export function renderIdCard(d,link='',publicView=false){
 const type=d.role==='owner'?'OWNER IDENTITY CARD':'EMPLOYEE IDENTITY CARD';
 const rows=[['Name',d.name,'idc-name'],['Designation',d.designation],['Department',d.department],['Emp ID',d.employee_code,'idc-emp'],['Blood group',d.blood_group],['Date of issue',dateLabel(d.issued_on)],['Valid till',dateLabel(d.valid_until)]].filter(x=>x[1]);
 const expired=d.valid_until&&d.valid_until<new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kolkata',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 return '<article class="idc-card" style="--idc-accent:'+E(accent(d.accent))+'" aria-label="'+E(type+' — '+d.name)+'">'+
 '<header class="idc-top"><div class="idc-brand">'+photo(d.logo,d.company,'logo')+'<div class="idc-company"><h2>'+E(d.company)+'</h2>'+(d.location?'<div class="idc-location">'+E(d.location)+'</div>':'')+(d.subtitle?'<p>'+E(d.subtitle)+'</p>':'')+'</div></div><div class="idc-label">'+E(type)+'</div></header>'+
 '<div class="idc-portrait-stage">'+photo(d.photo,d.name,'portrait')+'</div>'+
 '<div class="idc-body">'+(!d.active||expired?'<div class="idc-inactive">'+E(!d.active?'INACTIVE IDENTITY CARD':'EXPIRED IDENTITY CARD')+'</div>':'')+
 '<dl class="idc-details">'+rows.map(([label,val,cls])=>'<div class="idc-line '+E(cls||'')+'"><dt>'+E(label)+'</dt><dd>'+E(val)+'</dd></div>').join('')+'</dl>'+
 '<footer class="idc-footer"><div class="idc-contact">'+(d.email?'<span>EMAIL</span><strong>'+E(d.email)+'</strong>':'')+(d.mobile?'<span>MOBILE</span><strong>'+E(d.mobile)+'</strong>':'')+'<span class="idc-auth-label">IN-LIST Digital Identity</span><small>Identity information only; not an access or attendance credential.</small></div>'+
 '<div class="idc-qr-area">'+(link?'<canvas class="idc-qr" width="240" height="240" role="img" aria-label="Scan QR to view shared identity card"></canvas><small>Scan to view card</small>':'<div class="idc-qr-empty">QR available after sharing</div>')+'</div></footer></div></article>';
}
export function paintIdCardQR(root,link){if(!link)return;const c=root?.querySelector('.idc-qr');if(c)drawQR(c,link);}
