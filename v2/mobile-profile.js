import {E,title} from './ui.js';
import {avatarHtml,profilePhotoRecord} from './photos.js';
export const mobileProfileEnabled=s=>s.org!==null&&s.data?.me?.role==='employee'&&!!globalThis.matchMedia?.('(max-width:760px) and (pointer:coarse)')?.matches;
const icons={
 camera:'<path d="M3 7h5l2-3h4l2 3h5v14H3z"/><circle cx="12" cy="13" r="4"/>',
 edit:'<path d="m14 5 5 5M4 20l5-1L21 7l-5-5L4 14z"/>',
 card:'<rect x="2" y="5" width="20" height="14" rx="3"/><circle cx="8" cy="11" r="2"/><path d="M5 16c0-3 6-3 6 0m3-6h5m-5 4h5"/>',
 person:'<circle cx="12" cy="7" r="4"/><path d="M4 22v-3a8 8 0 0 1 16 0v3z"/>',
 mail:'<rect x="2" y="4" width="20" height="16" rx="3"/><path d="m3 6 9 7 9-7"/>',
 phone:'<path d="M4 3h4l2 5-3 3c2 3 3 4 6 6l3-3 5 2v4c-1 3-10 0-15-5S1 4 4 3z"/>',
 case:'<rect x="3" y="7" width="18" height="14" rx="2"/><path d="M8 7V3h8v4m-13 6h18m-9 0v3"/>',
 dept:'<rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/><rect x="14" y="14" width="7" height="7" rx="1"/>',
 hospital:'<path d="M3 21V6h18v15M1 21h22M12 8v6m-3-3h6m-5 10v-5h4v5"/>',
 check:'<path d="m5 12 4 4L19 6"/>',
 chevron:'<path d="m9 5 7 7-7 7"/>'
};
const icon=k=>'<svg class="mp-icon" viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">'+icons[k]+'</svg>';
const item=(i,label,value,extra='')=>'<div class="mp-row"><span class="mp-rowicon">'+icon(i)+'</span><div class="mp-rowtext"><span class="mp-label">'+E(label)+'</span><strong class="mp-value">'+E(value||'—')+'</strong></div>'+extra+'</div>';
export function renderMobileProfile(s,{branchName,managerName,lockNotice='',supportCard=''}) {
 const m=s.data.me,o=s.data.org,oid=s.org;
 const photoAct='photo-view:staff:'+oid+':'+m.id;
 const logoAct='photo-view:company:'+oid;
 return '<section class="mobile-profile" aria-label="My Profile">'
 +'<div class="mp-title"><h1>My Profile</h1><span>EMPLOYEE ACCOUNT</span></div>'
 +'<section class="mp-hero"><div class="mp-identity"><button class="mp-photo" data-act="'+E(photoAct)+'" type="button" aria-label="Profile photo">'+avatarHtml(profilePhotoRecord(s,'staff'),m.name)+'<span class="mp-camera">'+icon('camera')+'</span></button>'
 +'<div class="mp-identity-text"><h2>'+E(m.name)+'</h2><p>'+E(m.employee_code)+' · '+E(title(m.role))+'</p><span class="mp-verified">'+icon('check')+' Verified account</span></div></div>'
 +'<div class="mp-actions"><button type="button" class="mp-edit" data-act="profile-edit">'+icon('edit')+' Edit profile</button>'+(s.data.id_card_permissions?.enabled!==false?'<button type="button" class="mp-id" data-act="staff-id">'+icon('card')+' Employee ID card</button>':'')+'</div></section>'
 +'<section class="mp-panel"><h3>'+icon('person')+' Personal details</h3>'+lockNotice
 +item('mail','Email',m.email,'<span class="mp-email-verified">'+icon('check')+' Verified</span>')
 +item('phone','Phone',m.phone||'Not added')+item('case','Designation',m.designation)+item('dept','Department',m.department)+'</section>'
 +'<section class="mp-panel"><h3>'+icon('hospital')+' Organization</h3><button type="button" class="mp-company" data-act="'+E(logoAct)+'" aria-label="View company logo">'+avatarHtml(profilePhotoRecord(s,'company'),o.name,'company')+'<span class="mp-rowtext"><strong class="mp-company-name">'+E(o.name)+'</strong><small>View company logo</small></span><span class="mp-chevron">'+icon('chevron')+'</span></button>'
 +item('hospital','Branch',branchName)+item('person','Reporting manager',managerName)+'</section>'
 +supportCard+'</section>';
}
