-- New/re-saved drafts receive the letterhead layout and a company-specific logo
-- snapshot. Existing issued/received payloads, hashes and access remain untouched.
do $migration$
declare original text; updated text;
begin
 select pg_get_functiondef('public.inlist_v2_appointment_center(uuid,text,jsonb)'::regprocedure) into original;
 updated=replace(original,$old$  if l.id is null then insert into inlist_v2_private.appointment_letters(org_id,member_id,reference,payload,created_by) values(p_org,target,ref,v_payload,auth.uid()) returning * into l;$old$,$new$  v_payload=v_payload||jsonb_build_object(
   'letterhead_version',1,
   'letterhead_subtitle',left(trim(coalesce(p_data->>'letterhead_subtitle','')),180),
   'letterhead_footer',left(trim(coalesce(p_data->>'letterhead_footer','')),100),
   'letterhead_tagline',left(trim(coalesce(p_data->>'letterhead_tagline','')),80),
   'letterhead_logo',(select replace(encode(ph.image_data,'base64'),chr(10),'') from inlist_v2_private.profile_photos ph
    where ph.org_id=p_org and ph.kind='company' and ph.subject_id=p_org and ph.image_data is not null and octet_length(ph.image_data)<=150000)
  );
  if l.id is null then insert into inlist_v2_private.appointment_letters(org_id,member_id,reference,payload,created_by) values(p_org,target,ref,v_payload,auth.uid()) returning * into l;$new$);
 if updated=original then raise exception 'Appointment draft anchor missing; verify current migration';end if;
 original=updated;
 updated=replace(original,$old$'company_type',o.org_type,'city',o.developer_city,'signatory',a.name);end if;$old$,$new$'company_type',o.org_type,'city',o.developer_city,'signatory',a.name,
   'letterhead_defaults',(select jsonb_build_object('company_address',prev.payload->>'company_address','letterhead_subtitle',prev.payload->>'letterhead_subtitle','letterhead_footer',prev.payload->>'letterhead_footer','letterhead_tagline',prev.payload->>'letterhead_tagline')
    from inlist_v2_private.appointment_letters prev where prev.org_id=p_org and prev.deleted_at is null and prev.state in ('draft','issued','accepted') and prev.payload->>'letterhead_version'='1' order by prev.created_at desc,prev.id desc limit 1));end if;$new$);
 if updated=original then raise exception 'Appointment letterhead defaults anchor missing';end if;
 execute updated;
end $migration$;
