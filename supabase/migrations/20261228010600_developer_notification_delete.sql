-- Master Developer only; explicitly selected notification IDs; no data deleted during installation.
create index if not exists inlist_v2_notifications_company_cursor_idx on public.inlist_v2_notifications(org_id,created_at desc,id desc);
create or replace function public.inlist_v2_developer_notification(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare mid uuid; q text; month text; from_at timestamptz; until_at timestamptz; before_at timestamptz; before_id uuid;
 ids uuid[]; locked_ids uuid[]; why text; removed int; company_name text; member_name text;
begin
 if auth.uid() is null or not coalesce(inlist_v2_private.is_verified_developer(),false) then raise exception 'Master Developer required'; end if;
 select name into company_name from public.inlist_v2_organizations where id=p_org;
 if not found then raise exception 'Company not found';end if;
 mid=nullif(p_data->>'member_id','')::uuid;
 if mid is not null then
  select employee_code||' · '||name into member_name from public.inlist_v2_members where org_id=p_org and id=mid;
  if not found then raise exception 'Employee not found in this company';end if;
 end if;
 if p_action='list' then
  q=left(trim(coalesce(p_data->>'q','')),100);
  month=coalesce(p_data->>'month','');
  if month<>'' then
   if month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' then raise exception 'Invalid month';end if;
   from_at=(month||'-01')::timestamp at time zone 'Asia/Kolkata';
   until_at=((month||'-01')::timestamp+interval '1 month') at time zone 'Asia/Kolkata';
  end if;
  before_at=nullif(p_data->>'before_at','')::timestamptz;
  before_id=nullif(p_data->>'before_id','')::uuid;
  if (before_at is null)<>(before_id is null) then raise exception 'Invalid cursor';end if;
  return (select jsonb_build_object('company',company_name,'member',member_name,'rows',coalesce(jsonb_agg(x order by x.created_at desc,x.id desc),'[]'::jsonb),
   'next',case when count(*)=30 then (jsonb_agg(jsonb_build_object('at',x.created_at,'id',x.id) order by x.created_at desc,x.id desc))->-1 end)
   from (select n.id,n.member_id,m.name,m.employee_code,m.role,n.title,n.body,n.created_at,n.read_at
    from public.inlist_v2_notifications n join public.inlist_v2_members m on m.id=n.member_id and m.org_id=n.org_id
    where n.org_id=p_org and (mid is null or n.member_id=mid)
      and (q='' or strpos(lower(m.name),lower(q))>0 or strpos(lower(m.employee_code),lower(q))>0)
      and (from_at is null or n.created_at>=from_at and n.created_at<until_at)
      and (before_at is null or (n.created_at,n.id)<(before_at,before_id))
    order by n.created_at desc,n.id desc limit 30)x);
 end if;
 if p_action is distinct from 'delete' then raise exception 'Unknown notification control';end if;
 why=trim(coalesce(p_data->>'reason',''));
 if not coalesce((p_data->>'confirmed')::boolean,false) or length(why) not between 3 and 500 then raise exception 'Confirmation and audit reason required';end if;
 if jsonb_typeof(p_data->'ids') is distinct from 'array' then raise exception 'Select notifications';end if;
 if jsonb_array_length(p_data->'ids') not between 1 and 30 then raise exception 'Select 1 to 30 notifications';end if;
 select array_agg(distinct x::uuid) into ids from jsonb_array_elements_text(p_data->'ids') j(x);
 if cardinality(ids)<>jsonb_array_length(p_data->'ids') or array_position(ids,null) is not null then raise exception 'Invalid notification selection';end if;
 select array_agg(id) into locked_ids from (
  select n.id from public.inlist_v2_notifications n join public.inlist_v2_members m on m.id=n.member_id and m.org_id=n.org_id
  where n.org_id=p_org and (mid is null or n.member_id=mid) and n.id=any(ids) order by n.id for update of n
 ) x;
 if coalesce(cardinality(locked_ids),0)<>cardinality(ids) then raise exception 'Selection changed or notification not found in this scope; refresh';end if;
 perform 1 from public.inlist_v2_email_outbox where notification_id=any(ids) order by id for update;
 if exists(select from public.inlist_v2_email_outbox where notification_id=any(ids) and status='sending') then
  raise exception 'An email is currently sending; wait a moment and retry deletion';
 end if;
 update public.inlist_v2_email_outbox set notification_id=null,subject='[Notification deleted]',body='',recipient='[redacted]',
  status=case when status='pending' then 'failed' else status end,
  error=case when status='pending' then 'Cancelled: notification permanently deleted' else null end,lease_id=null
 where notification_id=any(ids);
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details)
 select p_org,auth.uid(),'developer:notification_delete',n.id,jsonb_build_object('member_id',n.member_id,'reason',why)
 from public.inlist_v2_notifications n where n.org_id=p_org and n.id=any(ids);
 delete from public.inlist_v2_notifications where org_id=p_org and id=any(ids) and (mid is null or member_id=mid);
 get diagnostics removed=row_count;
 if removed<>cardinality(ids) then raise exception 'Notification selection changed';end if;
 return jsonb_build_object('ok',true,'deleted',removed);
end $$;
revoke all on function public.inlist_v2_developer_notification(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_developer_notification(uuid,text,jsonb) to authenticated;
