-- Isolated synthetic test; requires existing staff_lifecycle.sql fixtures in same local transaction.
do $qa$
declare o uuid;o2 uuid;dev uuid;ownuid uuid;hruid uuid;mid uuid;flags jsonb;disabled jsonb;orig jsonb;current_flags jsonb;act text;blocked boolean;prior jsonb;
begin
 select id into o from public.inlist_v2_organizations where name='Synthetic Lifecycle QA';
 select id into o2 from public.inlist_v2_organizations where name='Other Synthetic QA';
 select id into dev from auth.users where email='qa-lifecycle-master@example.invalid';
 select id into ownuid from auth.users where email='qa-lifecycle-owner@example.invalid';
 select id into hruid from auth.users where email='qa-lifecycle-hr@example.invalid';
 select id into mid from public.inlist_v2_members where org_id=o and employee_code='001';
 if o is null or o2 is null or mid is null then raise exception 'Local fixtures required';end if;
 perform set_config('request.jwt.claim.sub',dev::text,true);
 flags=(public.inlist_v2_hr_extension_permissions(o,'get','{}'))->'flags';
 if flags is distinct from '{"recruitment":false,"branch_transfer":false,"employee_feedback":false,"smart_roster":false,"staff_lifecycle":true}'::jsonb then raise exception 'Incorrect defaults: %',flags;end if;
 -- Existing optional flag state must be preserved when only onboarding is toggled.
 flags=public.inlist_v2_hr_extension_permissions(o,'set',jsonb_build_object('expected',flags,'flags',flags||'{"recruitment":true,"smart_roster":true}'::jsonb,'reason','Fixture other permissions'))->'flags';
 orig=flags;disabled=flags||'{"staff_lifecycle":false}'::jsonb;
 select to_jsonb(t) into prior from inlist_v2_private.staff_lifecycle t where member_id=mid;
 perform public.inlist_v2_hr_extension_permissions(o,'set',jsonb_build_object('expected',flags,'flags',disabled,'reason','Fixture disable'));
 if inlist_v2_private.hr_extension_enabled(o,'staff_lifecycle') or not inlist_v2_private.hr_extension_enabled(o2,'staff_lifecycle') or not inlist_v2_private.hr_extension_enabled(o,'recruitment') or not inlist_v2_private.hr_extension_enabled(o,'smart_roster') then raise exception 'Incorrect cross-company or unrelated module state';end if;
 -- Developer keeps access to saved records despite company OFF.
 if (public.inlist_v2_staff_lifecycle(o,'get',jsonb_build_object('developer',true,'member_id',mid))#>>'{onboarding,identity}') is distinct from 'true' then raise exception 'Master access or data lost';end if;
 perform set_config('request.jwt.claim.sub',ownuid::text,true);
 current_flags=public.inlist_v2_hr_extension_permissions(o,'get','{}')->'flags';
 if current_flags is distinct from disabled then raise exception 'Flag state not delivered';end if;
 foreach act in array array['list','get','join','onboard','exit','settlement','manager_choices','manager_preview','manager_apply'] loop
  blocked=false;
  begin perform public.inlist_v2_staff_lifecycle(o,act,jsonb_build_object('developer',true,'member_id',mid));
  exception when others then blocked=sqlerrm='Onboarding & Exit Center disabled by Developer';end;
  if not blocked then raise exception 'OFF bypass: %',act;end if;
 end loop;
 blocked=false;begin perform public.inlist_v2_hr_extension_permissions(o,'set',jsonb_build_object('expected',disabled,'flags',orig,'reason','Owner bypass'));exception when others then blocked=sqlerrm='Master Developer required';end;if not blocked then raise exception 'Owner changed switch';end if;
 perform set_config('request.jwt.claim.sub',hruid::text,true);
 blocked=false;begin perform public.inlist_v2_staff_lifecycle(o,'list','{}');exception when others then blocked=sqlerrm='Onboarding & Exit Center disabled by Developer';end;if not blocked then raise exception 'HR bypass';end if;
 perform set_config('request.jwt.claim.sub',dev::text,true);
 perform public.inlist_v2_hr_extension_permissions(o,'set',jsonb_build_object('expected',disabled,'flags',orig,'reason','Fixture re-enable'));
 perform set_config('request.jwt.claim.sub',ownuid::text,true);
 if (public.inlist_v2_staff_lifecycle(o,'get',jsonb_build_object('member_id',mid))#>>'{onboarding,identity}') is distinct from 'true' then raise exception 'Re-enable lost records';end if;
 if (select to_jsonb(t) from inlist_v2_private.staff_lifecycle t where member_id=mid) is distinct from prior then raise exception 'Switch changed lifecycle records';end if;
 if has_function_privilege('anon','public.inlist_v2_staff_lifecycle(uuid,text,jsonb)','execute') or has_function_privilege('anon','public.inlist_v2_hr_extension_permissions(uuid,text,jsonb)','execute') or has_table_privilege('authenticated','inlist_v2_private.hr_extension_permissions','select') then raise exception 'Permission exposure';end if;
end $qa$;
select 'PASS: default ON; Master only; all 9 lifecycle API actions denied OFF; owner/HR cannot bypass; Master access and stored records preserved; other flags and tenants unchanged' result;
