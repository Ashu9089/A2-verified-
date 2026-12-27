-- Biometric payroll accepts approved correction requests and actual manual
-- punches explicitly inserted through Developer's authorized audited correction
-- action. Plain manual, QR, GPS and unapproved requests remain excluded.
create index if not exists inlist_v2_audit_manual_correction_idx
 on public.inlist_v2_audit(org_id,item_id) where action='control:punch_add';
create index if not exists inlist_v2_developer_punch_audit_lookup
 on inlist_v2_private.developer_punch_corrections(org_id,member_id,punch_id);

create or replace function inlist_v2_private.payroll_manual_verified(punch public.inlist_v2_punches)
returns boolean language sql stable set search_path='' as $$
 select (punch).source='manual' and (
  exists(select from public.inlist_v2_requests r where r.org_id=(punch).org_id and r.member_id=(punch).member_id and r.kind='correction' and r.status='approved' and (punch).external_id='correction:'||r.id::text)
  or exists(select from public.inlist_v2_audit a where a.org_id=(punch).org_id and a.item_id=(punch).id
    and a.action='control:punch_add' and a.actor is not null and length(trim(coalesce(a.details->>'reason','')))>=3
    and (a.details->>'status'=(punch).direction or exists(
      select from inlist_v2_private.developer_punch_corrections x where x.org_id=(punch).org_id and x.member_id=(punch).member_id and x.punch_id=(punch).id
       and x.after_record->>'direction'=(punch).direction and (x.after_record->>'punch_at')::timestamptz=(punch).punch_at))))
$$;
revoke all on function inlist_v2_private.payroll_manual_verified(public.inlist_v2_punches) from public,anon,authenticated;

do $m$
declare d text; olddef text;
begin
 olddef=pg_get_functiondef('inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean)'::regprocedure);
 d=replace(olddef,$old$and (not p_payroll or p.source='biometric' or (p.source='manual' and exists(select from public.inlist_v2_requests rr where rr.org_id=p.org_id and rr.member_id=p.member_id and rr.kind='correction' and rr.status='approved' and p.external_id='correction:'||rr.id::text)))$old$,
 $new$and (not p_payroll or p.source='biometric' or (p.source='manual' and inlist_v2_private.payroll_manual_verified(p)))$new$);
 if olddef=d then raise exception 'Payroll source predicate not found';end if;
 olddef=d;
 d=replace(d,$old$and c.punch_id=p.id) auto$old$,
 $new$and c.punch_id=p.id) auto,case when p.source='manual' then inlist_v2_private.payroll_manual_verified(p) else false end verified_manual$new$);
 if olddef=d then raise exception 'Manual source metadata not found';end if;
 olddef=d;
 d=replace(d,$old$lag(p.direction) over w prior_direction$old$,
 $new$lag(p.direction) over w prior_direction,lag(p.verified_manual) over w prior_verified_manual$new$);
 if olddef=d then raise exception 'Manual source sequence not found';end if;
 olddef=d;
 d=replace(d,$old$(p.source='biometric' and not p.auto and p.prior_source='manual')
       or (p.source='manual' and p.prior_source='biometric' and not p.prior_auto)$old$,
 $new$(p.source='biometric' and p.prior_source='manual' and (not p.auto or p.prior_verified_manual))
       or (p.source='manual' and p.prior_source='biometric' and (not p.prior_auto or p.verified_manual))$new$);
 if olddef=d then raise exception 'Same-direction manual duplicate predicate not found';end if;
 execute d;
 -- Keep summary counts and review guards consistent with the exact source
 -- policy used for salary arithmetic; do not count unverified manual punches.
 olddef=pg_get_functiondef('inlist_v2_private.payroll_quote(uuid,uuid,date,date,numeric,numeric)'::regprocedure);
 d=replace(olddef,$old$p.source='manual' and exists(select from public.inlist_v2_requests x where x.org_id=p.org_id and x.member_id=p.member_id and x.kind='correction' and x.status='approved' and p.external_id='correction:'||x.id::text)$old$,
 $new$p.source='manual' and inlist_v2_private.payroll_manual_verified(p)$new$);
 if olddef=d or (length(d)-length(replace(d,'payroll_manual_verified','')))/length('payroll_manual_verified')<>2 then raise exception 'Payroll quote source counts not patched';end if;
 execute d;
end $m$;
revoke all on function inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean) from public,anon,authenticated;
revoke all on function inlist_v2_private.payroll_quote(uuid,uuid,date,date,numeric,numeric) from public,anon,authenticated;
