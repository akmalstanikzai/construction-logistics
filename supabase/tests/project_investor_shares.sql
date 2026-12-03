-- Run against a disposable database after all migrations. Fixtures roll back.
begin;
insert into auth.users(id) values ('00000000-0000-0000-0000-000000000001');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
insert into public.investors(id, first_name, last_name, inheritor_name) values
 ('00000000-0000-0000-0000-000000000011', 'Investor', 'A', 'Heir'),
 ('00000000-0000-0000-0000-000000000012', 'Investor', 'B', 'Heir');
set local role authenticated;
insert into public.investments(investor_id, amount, investment_date) values
 ('00000000-0000-0000-0000-000000000011', 200, '2026-01-01'),
 ('00000000-0000-0000-0000-000000000012', 800, '2026-01-01'),
 ('00000000-0000-0000-0000-000000000012', 100, '2026-01-11');
select public.withdraw_investment('00000000-0000-0000-0000-000000000011', 100, '2026-01-11', '');
do $$ declare s jsonb; begin
 s := public.calculate_investor_shares('2026-01-01', '2026-01-20');
 if (s->'rows'->0->>'weighted_percentage')::numeric <> 15 then raise exception 'Expected A average of 15%%: %', s; end if;
 if (s->'rows'->1->>'weighted_percentage')::numeric <> 85 then raise exception 'Expected B average of 85%%'; end if;
 if (s->'rows'->0->>'current_percentage')::numeric <> 10 then raise exception 'Expected current A share 10%%'; end if;
 s := public.calculate_investor_shares('2025-12-31', '2026-01-01');
 if (s->>'unallocated_percentage')::numeric <> 50 then raise exception 'Expected half period unfunded'; end if;
 s := public.calculate_investor_shares('2026-01-11', '2026-01-11');
 if (s->'rows'->0->>'weighted_percentage')::numeric <> 10 then raise exception 'Same-day change must apply that day'; end if;
end $$;
reset role;
insert into public.projects(id, name, code_number, total_price, project_base, start_date, status) values
 ('00000000-0000-0000-0000-000000000021', 'Snapshot test', 'SNAPSHOT-TEST', 0, 'Murabeha', (statement_timestamp() at time zone 'Asia/Kabul')::date, 'in_progress');
set local role authenticated;
update public.projects set status='submitted' where id='00000000-0000-0000-0000-000000000021';
create temporary table saved_snapshot as select public.project_investor_shares('00000000-0000-0000-0000-000000000021') as data;
-- All three mutation types, including backdated writes, must leave frozen shares intact.
update public.investments set amount=300 where investor_id='00000000-0000-0000-0000-000000000011' and kind='deposit';
insert into public.investments(investor_id, amount, investment_date) values ('00000000-0000-0000-0000-000000000011', 999, '2025-01-01');
delete from public.investments where investor_id='00000000-0000-0000-0000-000000000011' and amount=999;
delete from public.investors where id='00000000-0000-0000-0000-000000000011';
update public.projects set status='completed' where id='00000000-0000-0000-0000-000000000021';
do $$ begin
 if public.project_investor_shares('00000000-0000-0000-0000-000000000021') <> (select data from saved_snapshot) then raise exception 'Snapshot changed'; end if;
 begin
   update public.projects set status='in_progress' where id='00000000-0000-0000-0000-000000000021';
   raise exception 'Reopening should fail';
 exception when raise_exception then
   if SQLERRM = 'Reopening should fail' then raise; end if;
 end;
 begin
   update public.projects set start_date='2026-01-01' where id='00000000-0000-0000-0000-000000000021';
   raise exception 'Changing frozen start date should fail';
 exception when raise_exception then
   if SQLERRM = 'Changing frozen start date should fail' then raise; end if;
 end;
 begin
   update public.projects set investor_share_snapshot='{}' where id='00000000-0000-0000-0000-000000000021';
   raise exception 'Client snapshot write should fail';
 exception when insufficient_privilege then null;
 end;
end $$;
reset role;
-- A late investor has zero share before their recorded deposit date.
insert into public.investors(id, first_name, last_name, inheritor_name) values
 ('00000000-0000-0000-0000-000000000013', 'Investor', 'C', 'Heir');
set local role authenticated;
insert into public.investments(investor_id, amount, investment_date) values
 ('00000000-0000-0000-0000-000000000013', 900, '2026-01-11');
do $$ declare s jsonb; begin
 s := public.calculate_investor_shares('2026-01-01', '2026-01-20');
 if abs((s->'rows'->1->>'weighted_percentage')::numeric - 25) > 0.000001 then raise exception 'Late investor should average 25%%'; end if;
end $$;
-- Invalid historical withdrawals must not silently produce made-up percentages.
select public.withdraw_investment('00000000-0000-0000-0000-000000000013', 100, '2025-12-31', 'Backdated');
do $$ begin
 begin
   perform public.calculate_investor_shares('2025-12-31', '2026-01-20');
   raise exception 'Negative history should fail';
 exception when raise_exception then
   if SQLERRM = 'Negative history should fail' then raise; end if;
 end;
end $$;
rollback;
