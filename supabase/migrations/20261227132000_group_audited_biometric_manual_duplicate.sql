-- A verified developer-corrected biometric event can duplicate a manual
-- correction within the same minute. Collapse the same-direction pair only,
-- retaining both original records and the developer's chosen machine time.
-- Opposite-direction events and unrelated manual/GPS/QR punches remain distinct.
do $m$
declare olddef text; def text;
begin
 olddef=pg_get_functiondef('inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean)'::regprocedure);
 def=replace(olddef,$old$lag(p.auto) over w prior_auto$old$,$new$lag(p.auto) over w prior_auto,lag(p.source) over w prior_source,lag(p.direction) over w prior_direction$new$);
 if def=olddef then raise exception 'Sequence definition changed';end if;
 olddef=def;
 def=replace(def,$old$case when p.auto and p.prior_auto and p.punch_at-p.prior_at<=interval '2 minutes' then 0 else 1 end$old$,
 $new$case when p.punch_at-p.prior_at<=interval '2 minutes' and (
     (p.auto and p.prior_auto) or
     (p.direction=p.prior_direction and (
       (p.source='biometric' and not p.auto and p.prior_source='manual')
       or (p.source='manual' and p.prior_source='biometric' and not p.prior_auto)
     ))) then 0 else 1 end$new$);
 if def=olddef then raise exception 'Duplicate grouping definition changed';end if;
 olddef=def;
 def=replace(def,$old$order by c.duty,c.grp,case when c.effective_dir='in' then b.punch_at end asc,$old$,
 $new$order by c.duty,c.grp,case when b.source='biometric' and not b.auto then 0 when b.source='biometric' then 1 else 2 end,
     case when c.effective_dir='in' then b.punch_at end asc,$new$);
 if def=olddef then raise exception 'Representative event definition changed';end if;
 execute def;
end $m$;
revoke all on function inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean) from public,anon,authenticated;
