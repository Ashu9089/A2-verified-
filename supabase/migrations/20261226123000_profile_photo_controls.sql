-- Photos are private, fetched only when viewed; never included in organization snapshots.
create table if not exists inlist_v2_private.profile_photos (
 org_id uuid not null references public.inlist_v2_organizations(id) on delete cascade,
 kind text not null check(kind in ('staff','company')),
 subject_id uuid not null,
 member_id uuid,
 image_data bytea,
 self_upload_allowed boolean not null default true,
 updated_by uuid not null,
 updated_at timestamptz not null default now(),
 primary key(org_id,kind,subject_id),
 foreign key(org_id,member_id) references public.inlist_v2_members(org_id,id) on delete cascade,
 check((kind='company' and subject_id=org_id and member_id is null) or (kind='staff' and member_id is not null and subject_id=member_id)),
 check(image_data is null or octet_length(image_data)<=150000)
);
create index if not exists inlist_profile_photos_member_idx on inlist_v2_private.profile_photos(org_id,member_id) where member_id is not null;
create table if not exists inlist_v2_private.profile_photo_audit (
 id bigint generated always as identity primary key,org_id uuid not null,kind text not null,subject_id uuid not null,
 actor uuid not null, action text not null,created_at timestamptz not null default now(),
 image_bytes integer, self_upload_allowed boolean
);
alter table inlist_v2_private.profile_photos enable row level security;
alter table inlist_v2_private.profile_photo_audit enable row level security;
revoke all on inlist_v2_private.profile_photos,inlist_v2_private.profile_photo_audit from public,anon,authenticated;

-- Validate JPEG framing and SOF dimensions (the browser re-encodes the image with no metadata).
create or replace function inlist_v2_private.photo_jpeg_size(b bytea)
returns integer[] language plpgsql immutable strict set search_path='' as $$
declare n int:=octet_length(b); pos int:=2; marker int; len int; w int; h int;
begin
 if n<16 or n>150000 or get_byte(b,0)<>255 or get_byte(b,1)<>216 or get_byte(b,n-2)<>255 or get_byte(b,n-1)<>217 then raise exception 'Invalid JPEG image';end if;
 while pos<n-2 loop
  if get_byte(b,pos)<>255 then raise exception 'Invalid JPEG header';end if;
  while pos<n-2 and get_byte(b,pos)=255 loop pos=pos+1;end loop;
  if pos>=n-2 then exit;end if;
  marker=get_byte(b,pos);pos=pos+1;
  if marker in (217,218) then exit;end if;
  if marker=1 or marker between 208 and 215 then continue;end if;
  if pos+1>=n then raise exception 'Invalid JPEG segment';end if;
  len=get_byte(b,pos)*256+get_byte(b,pos+1);
  if len<2 or pos+len>n then raise exception 'Invalid JPEG segment';end if;
  if marker in (192,193,194,195,197,198,199,201,202,203,205,206,207) then
   if len<8 then raise exception 'Invalid JPEG dimensions';end if;
   h=get_byte(b,pos+3)*256+get_byte(b,pos+4);w=get_byte(b,pos+5)*256+get_byte(b,pos+6);
   return array[w,h];
  end if;
  pos=pos+len;
 end loop;
 raise exception 'JPEG dimensions missing';
end $$;
revoke all on function inlist_v2_private.photo_jpeg_size(bytea) from public,anon,authenticated;

create or replace function public.inlist_v2_profile_photo(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype; m public.inlist_v2_members%rowtype; o public.inlist_v2_organizations%rowtype;
 e text;kind_name text;target uuid;mid uuid;is_self boolean:=false;manager boolean:=false;viewer boolean:=false;
 photo inlist_v2_private.profile_photos%rowtype; raw bytea; img text; dims integer[]; expected integer;
begin
 e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified email required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 kind_name=p_data->>'kind';if kind_name not in ('company','staff') or kind_name is null then raise exception 'Invalid photo target';end if;
 select * into o from public.inlist_v2_organizations where id=p_org;
 if not found then raise exception 'Organization access denied';end if;
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and enabled and not suspended and o.active and o.archived_at is null and o.suspended_at is null;
 if kind_name='company' then
  target=p_org;manager=inlist_v2_private.regional_can(p_org,'company_profile') or coalesce(a.role='owner',false);
  viewer=manager or a.id is not null or inlist_v2_private.regional_can(p_org,'scope');expected=512;
 else
  mid=nullif(p_data->>'member_id','')::uuid;
  select * into m from public.inlist_v2_members where org_id=p_org and id=mid;
  if not found then raise exception 'Employee access denied';end if;
  target=m.id;is_self=coalesce(a.id=m.id,false);
  manager=inlist_v2_private.regional_can(p_org,'staff') or (not is_self and coalesce(inlist_v2_private.can_manage(a,m,'employees'),false));
  viewer=is_self or manager;expected=384;
 end if;
 if not viewer then raise exception 'Photo access denied';end if;
 if p_action='get' then
  select * into photo from inlist_v2_private.profile_photos where org_id=p_org and kind=kind_name and subject_id=target;
  return jsonb_build_object('kind',kind_name,'name',case when kind_name='company' then o.name else m.name end,
   'image',case when photo.image_data is null then null else replace(encode(photo.image_data,'base64'),chr(10),'') end,
   'has_photo',photo.image_data is not null,'size_bytes',octet_length(photo.image_data),'pixels',expected,
   'can_manage',manager,'self_allowed',coalesce(photo.self_upload_allowed,true),'can_upload',manager or is_self and coalesce(photo.self_upload_allowed,true),
   'locked',kind_name='staff' and not coalesce(photo.self_upload_allowed,true),'updated_at',photo.updated_at);
 end if;
 if p_action in ('upload','replace') then
  if not manager and not (is_self and p_action='upload') then raise exception 'Photo change permission required';end if;
  if p_action='replace' and not manager then raise exception 'Manager required';end if;
  img=coalesce(p_data->>'image','');
  if length(img)>200000 or length(img)<24 or img !~ '^[A-Za-z0-9+/]+={0,2}$' then raise exception 'Invalid image or image too large';end if;
  raw=decode(img,'base64');dims=inlist_v2_private.photo_jpeg_size(raw);
  if dims<>array[expected,expected] then raise exception 'Image must be resized to % × % pixels',expected,expected;end if;
  insert into inlist_v2_private.profile_photos as p(org_id,kind,subject_id,member_id,image_data,self_upload_allowed,updated_by)
  values(p_org,kind_name,target,mid,raw,false,auth.uid())
  on conflict(org_id,kind,subject_id) do update set image_data=excluded.image_data,self_upload_allowed=false,updated_by=auth.uid(),updated_at=now()
  where manager or p.self_upload_allowed
  returning * into photo;
  if not found then raise exception 'Profile photo is locked. Ask your company or Developer for one-time change permission.';end if;
 elsif p_action='remove' then
  if not manager then raise exception 'Manager required';end if;
  insert into inlist_v2_private.profile_photos as p(org_id,kind,subject_id,member_id,image_data,self_upload_allowed,updated_by)
  values(p_org,kind_name,target,mid,null,false,auth.uid())
  on conflict(org_id,kind,subject_id) do update set image_data=null,self_upload_allowed=false,updated_by=auth.uid(),updated_at=now() returning * into photo;
 elsif p_action in ('grant','lock') then
  if not manager or kind_name<>'staff' then raise exception 'Staff photo permission requires manager';end if;
  insert into inlist_v2_private.profile_photos as p(org_id,kind,subject_id,member_id,self_upload_allowed,updated_by)
  values(p_org,kind_name,target,mid,p_action='grant',auth.uid())
  on conflict(org_id,kind,subject_id) do update set self_upload_allowed=excluded.self_upload_allowed,updated_by=auth.uid(),updated_at=now() returning * into photo;
 else raise exception 'Invalid photo action';end if;
 insert into inlist_v2_private.profile_photo_audit(org_id,kind,subject_id,actor,action,image_bytes,self_upload_allowed)
 values(p_org,kind_name,target,auth.uid(),p_action,octet_length(photo.image_data),photo.self_upload_allowed);
 return jsonb_build_object('ok',true,'has_photo',photo.image_data is not null,'self_allowed',photo.self_upload_allowed);
end $$;
revoke all on function public.inlist_v2_profile_photo(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_profile_photo(uuid,text,jsonb) to authenticated;
