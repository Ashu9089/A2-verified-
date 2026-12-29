-- V59: keep all stored device punches and explicit Developer corrections.
-- Extend the read-time direction inference for new unrostered daytime punches
-- when no unresolved previous-duty IN can explain a morning OUT.
-- Existing dates before this release, published shifts and payroll review gates remain.
do $migration$
declare original text; changed text;
begin
 original=pg_get_functiondef('inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean)'::regprocedure);
 changed=replace(original,$old$ ), chosen as (
   select f.*,$old$,$new$ ), base_chosen as (
   select f.*,$new$);
 if changed=original then raise exception 'Expected biometric chosen CTE missing';end if;
 original=changed;
 changed=replace(original,$old$bool_and(g.auto) over w all_auto, bool_and(g.trusted) over w all_trusted,$old$,$new$bool_and(g.auto) over w all_auto, bool_and(g.trusted) over w all_trusted, bool_or(g.mixed) over w day_mixed,$new$);
 if changed=original then raise exception 'Expected biometric day mixed evidence missing';end if;original=changed;
 changed=replace(original,$old$       else f.first_dir end effective_dir
   from facts f
 ), selected as ($old$,$new$       else f.first_dir end base_dir
   from facts f
 ), previous_duty as (
   -- Use the already normalized final endpoint, not just the previous raw tag.
   -- A real late IN without a closing OUT must protect the next morning's exit.
   select distinct on (b.duty) b.duty,b.last_at,b.base_dir,b.scheduled,b.n,b.day_first_dir
   from base_chosen b order by b.duty,b.grp desc
 ), chosen as (
   select f.*,
     case
       when f.duty<date '2026-12-29' or f.scheduled or not f.all_auto or f.day_first_dir<>'out' or f.n not in (1,2) then f.base_dir
       -- Preserve an apparent overnight exit when the preceding duty has an
       -- unresolved IN (or a recent ambiguous lone OUT that may have been IN).
       when pr.last_at is not null and f.day_first-pr.last_at between interval '0 seconds' and interval '24 hours'
          and (pr.base_dir='in' or not pr.scheduled and pr.n=1 and pr.day_first_dir='out')
        then f.first_dir
       -- Single isolated daytime arrival mislabelled OUT: provisional IN only.
       -- No invented OUT and no bypass of the existing unrostered review flag.
       when f.n=1 and not f.day_mixed
         and (f.day_first at time zone 'Asia/Kolkata')::time between time '05:00' and time '12:00'
        then 'in'
       -- A later credible end-of-day scan may have either raw tag; reverse the
       -- first OUT and close with the second scan. Short, multi-group, or mixed
       -- unrostered evidence is not treated as a new complete pair.
       when f.n=2 and f.day_last_dir in ('in','out') and not f.day_mixed
         and f.day_last-f.day_first between interval '4 hours' and interval '14 hours'
         and (f.day_first at time zone 'Asia/Kolkata')::time between time '05:00' and time '12:00'
         and (f.day_last at time zone 'Asia/Kolkata')::time between time '13:00' and time '21:00'
        then case when f.k=1 then 'in' else 'out' end
       else f.base_dir end effective_dir
   from base_chosen f left join previous_duty pr on pr.duty=f.duty-1
 ), selected as ($new$);
 if changed=original then raise exception 'Expected biometric chosen endpoint missing';end if;
 execute changed;
end $migration$;
revoke all on function inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean) from public,anon,authenticated;
