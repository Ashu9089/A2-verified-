-- New billing is opt-in; migration creates no charges or changes existing plans.
create table inlist_v2_private.billing_settings (
 org_id uuid primary key references public.inlist_v2_organizations(id), billing_mode text not null default 'free' check(billing_mode in ('free','paid')),
 rate_per_staff numeric(12,2) not null default 0 check(rate_per_staff between 0 and 100000),
 gate_reports boolean not null default false, previous_report_mode text check(previous_report_mode in ('feature','plan','blocked')),
 updated_at timestamptz not null default now()
);
create table inlist_v2_private.billing_invoices (
 id uuid primary key default gen_random_uuid(), org_id uuid not null references public.inlist_v2_organizations(id),
 billing_month date not null check(extract(day from billing_month)=1), staff_count integer not null check(staff_count>=0),
 rate_per_staff numeric(12,2) not null check(rate_per_staff between 0 and 100000), amount numeric(18,2) not null check(amount=staff_count*rate_per_staff),
 staff_counted_at timestamptz not null default now(), due_on date not null,
 status text not null default 'unpaid' check(status in ('unpaid','paid','void')), paid_on date, reference text not null default '', updated_at timestamptz not null default now(),
 unique(org_id,billing_month), check((status='paid')=(paid_on is not null))
);
alter table inlist_v2_private.billing_settings enable row level security;
alter table inlist_v2_private.billing_invoices enable row level security;
revoke all on inlist_v2_private.billing_settings,inlist_v2_private.billing_invoices from public,anon,authenticated;
create or replace function public.inlist_v2_billing(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.inlist_v2_organizations%rowtype; s inlist_v2_private.billing_settings%rowtype; inv inlist_v2_private.billing_invoices%rowtype;
 n int; mode text; rate numeric; gate boolean; prev text; next_report text; expiry date; mon date; due date; paid date; status_value text; why text; ref text; rows jsonb; invoice_id uuid; day_ist date=(now() at time zone 'Asia/Kolkata')::date;
begin
 if auth.uid() is null or not coalesce(inlist_v2_private.is_verified_developer(),false) then raise exception 'Master Developer required';end if;
 if p_action is null or p_action not in ('get','settings','invoice','payment','renew') then raise exception 'Unknown billing action';end if;
 if p_action='get' then select * into o from public.inlist_v2_organizations where id=p_org;
 else select * into o from public.inlist_v2_organizations where id=p_org for update;end if;
 if not found then raise exception 'Company unavailable';end if;
 select * into s from inlist_v2_private.billing_settings where org_id=p_org;
 select count(*) into n from public.inlist_v2_members where org_id=p_org and role<>'owner' and enabled and not suspended and staff_trashed_at is null;
 if p_action='get' then
  select coalesce(jsonb_agg(to_jsonb(x) order by x.billing_month desc),'[]'::jsonb) into rows from (select * from inlist_v2_private.billing_invoices where org_id=p_org order by billing_month desc limit 60)x;
  return jsonb_build_object('company',o.name,'company_code',o.code,'legacy_plan',o.plan,'expires_on',o.expires_on,'report_export_mode',o.report_export_mode,'billing_mode',coalesce(s.billing_mode,'free'),'rate_per_staff',coalesce(s.rate_per_staff,0),'gate_reports',coalesce(s.gate_reports,false),'staff_count',n,'invoices',rows,'today_ist',day_ist);
 end if;
 why=trim(coalesce(p_data->>'reason',''));
 if length(why) not between 3 and 1000 or p_data->'confirmed' is distinct from 'true'::jsonb then raise exception 'Confirmation and audit reason required';end if;
 if p_action='settings' then
  mode=p_data->>'billing_mode';rate=coalesce(nullif(p_data->>'rate_per_staff','')::numeric,0);gate=coalesce((p_data->>'gate_reports')::boolean,false);expiry=nullif(p_data->>'expires_on','')::date;
  if mode not in ('free','paid') or mode is null or rate<0 or rate>100000 or round(rate,2)<>rate then raise exception 'Invalid billing mode or per-staff rate';end if;
  if mode='paid' and (rate<=0 or expiry is null) then raise exception 'Paid billing requires a positive rate and expiry date';end if;
  if mode='free' then rate=0;gate=false;expiry=null;end if;
  next_report=o.report_export_mode;prev=s.previous_report_mode;
  if coalesce(s.gate_reports,false) and not gate then if o.report_export_mode='plan' and prev='feature' then next_report='feature';end if;prev=null;end if;
  if gate and not coalesce(s.gate_reports,false) then prev=o.report_export_mode;if o.report_export_mode='feature' then next_report='plan';end if;end if;
  if gate and o.report_export_mode='feature' then next_report='plan';prev='feature';end if;
  if mode='paid' then update public.inlist_v2_organizations set plan='paid',expires_on=expiry,report_export_mode=next_report where id=p_org;
  elsif s.billing_mode='paid' then update public.inlist_v2_organizations set plan='free',expires_on=null,report_export_mode=next_report where id=p_org;end if;
  insert into inlist_v2_private.billing_settings(org_id,billing_mode,rate_per_staff,gate_reports,previous_report_mode) values(p_org,mode,rate,gate,prev)
   on conflict(org_id) do update set billing_mode=excluded.billing_mode,rate_per_staff=excluded.rate_per_staff,gate_reports=excluded.gate_reports,previous_report_mode=excluded.previous_report_mode,updated_at=now();
 elsif p_action='invoice' then
  if s.billing_mode is distinct from 'paid' then raise exception 'Free billing does not generate invoices';end if;
  mon=(p_data->>'billing_month')::date;due=(p_data->>'due_on')::date;
  if mon is null or extract(day from mon)<>1 or mon>date_trunc('month',day_ist::timestamp)::date or due is null or due<mon then raise exception 'Select current or previous billing month and valid due date';end if;
  if (p_data->>'expected_staff_count')::int is distinct from n or (p_data->>'expected_rate')::numeric is distinct from s.rate_per_staff then raise exception 'Staff count or rate changed. Review invoice again';end if;
  if exists(select from inlist_v2_private.billing_invoices where org_id=p_org and billing_month=mon) then raise exception 'Invoice already exists for this company and month';end if;
  insert into inlist_v2_private.billing_invoices(org_id,billing_month,staff_count,rate_per_staff,amount,due_on) values(p_org,mon,n,s.rate_per_staff,n*s.rate_per_staff,due) returning id into invoice_id;
 elsif p_action='payment' then
  invoice_id=(p_data->>'invoice_id')::uuid;select * into inv from inlist_v2_private.billing_invoices where org_id=p_org and id=invoice_id for update;
  if not found then raise exception 'Invoice unavailable';end if;
  status_value=p_data->>'status';paid=nullif(p_data->>'paid_on','')::date;ref=left(trim(coalesce(p_data->>'reference','')),100);
  if status_value not in ('unpaid','paid','void') or status_value is null or (status_value='paid' and (paid is null or paid>day_ist)) then raise exception 'Invalid manual payment status/date';end if;
  if status_value<>'paid' then paid=null;end if;
  update inlist_v2_private.billing_invoices set status=status_value,paid_on=paid,reference=ref,updated_at=now() where id=invoice_id and org_id=p_org;
 else
  if s.billing_mode is distinct from 'paid' then raise exception 'Renewal requires paid billing';end if;
  expiry=nullif(p_data->>'expires_on','')::date;if expiry is null or expiry<day_ist then raise exception 'Renew through today or a future date';end if;
  if o.expires_on is not null and expiry<o.expires_on then raise exception 'Renewal cannot shorten expiry; use billing settings';end if;
  if s.gate_reports and o.report_export_mode='feature' then update inlist_v2_private.billing_settings set previous_report_mode='feature',updated_at=now() where org_id=p_org;end if;
  update public.inlist_v2_organizations set plan='paid',expires_on=expiry,report_export_mode=case when s.gate_reports and report_export_mode='feature' then 'plan' else report_export_mode end where id=p_org;
 end if;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'developer:billing_'||p_action,coalesce(invoice_id,p_org),jsonb_build_object('reason',why,'billing_mode',mode,'rate',rate,'expiry',expiry,'month',mon,'payment_status',status_value,'prior_plan',o.plan,'prior_expiry',o.expires_on));
 return jsonb_build_object('ok',true,'invoice_id',invoice_id);
end $$;
revoke all on function public.inlist_v2_billing(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_billing(uuid,text,jsonb) to authenticated;
-- Add the actual billing label only to the existing Master Developer overview.
do $$
declare src text; target text:=$old$to_jsonb(x)||jsonb_build_object('staff_count',(select count(*) from public.inlist_v2_members m where m.org_id=x.id and m.enabled),'branch_count',(select count(*) from public.inlist_v2_branches b where b.org_id=x.id))$old$;
replacement text:=$new$to_jsonb(x)||jsonb_build_object('billing_mode',coalesce((select bs.billing_mode from inlist_v2_private.billing_settings bs where bs.org_id=x.id),'free'),'staff_count',(select count(*) from public.inlist_v2_members m where m.org_id=x.id and m.enabled),'branch_count',(select count(*) from public.inlist_v2_branches b where b.org_id=x.id))$new$;
begin
 src=pg_get_functiondef('public.inlist_v2_snapshot(uuid)'::regprocedure);
 if (length(src)-length(replace(src,target,'')))/length(target)<>1 then raise exception 'Unexpected Master billing overview definition';end if;
 execute replace(src,target,replacement);
end $$;
