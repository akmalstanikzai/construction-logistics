-- Run ONLY before the separation migration on a disposable database. This test
-- applies the migration inside a transaction and rolls back schema and fixtures.
begin;
insert into auth.users(id) values('e0000000-0000-0000-0000-000000000001');
select set_config('request.jwt.claim.sub','e0000000-0000-0000-0000-000000000001',true);
insert into public.facilitators(id,first_name,last_name,phone_number,inheritor_name,inheritor_phone_number)
values('e0000000-0000-0000-0000-000000000011','Historical','Facilitator','0700000001','Heir','0700000002');
insert into public.investors(id,first_name,last_name,inheritor_name,facilitator_id)
values('e0000000-0000-0000-0000-000000000012','Historical','Investor','Heir','e0000000-0000-0000-0000-000000000011');
insert into public.investments(investor_id,amount,investment_date)
values('e0000000-0000-0000-0000-000000000012',1000,current_date);
insert into public.projects(id,name,code_number,total_price,project_base,start_date)
values('e0000000-0000-0000-0000-000000000021','Historical remuneration','REM-MIGRATION',1000,'Murabeha',current_date);
select public.save_remuneration_split(0,100);
do $$ declare preview jsonb; begin
 preview:=public.calculate_project_settlement('e0000000-0000-0000-0000-000000000021');
 perform public.change_project_status('e0000000-0000-0000-0000-000000000021','submitted',preview);
 perform public.change_project_status('e0000000-0000-0000-0000-000000000021','completed',preview);
 perform public.withdraw_remuneration('e0000000-0000-0000-0000-000000000031','facilitator','e0000000-0000-0000-0000-000000000011',50,current_date,'Historical payment');
 if public.available_cash()<>1925 then raise exception 'Legacy fixture cash incorrect'; end if;
end $$;
savepoint before_migration;
\ir ../../migrations/20261210101146_separate_remuneration_payments.sql
set local role authenticated;
do $$ declare state jsonb; begin
 if public.available_cash()<>1780 then raise exception 'Migration deducted historical paid remuneration twice'; end if;
 state:=public.remuneration_distribution_status();
 if (state->>'earned')::numeric<>195 or (state->>'paid')::numeric<>50 or (state->>'balance')::numeric<>145 then raise exception 'Migration changed earnings or payment history: %',state; end if;
 if (select count(*) from public.remuneration_withdrawals)<>1 then raise exception 'Migration rewrote payment history'; end if;
 perform public.pay_remuneration('e0000000-0000-0000-0000-000000000032','facilitator','e0000000-0000-0000-0000-000000000011',25,current_date,'Independent payment');
 if public.available_cash()<>1780 then raise exception 'New payment changed cash'; end if;
 if (public.remuneration_distribution_status()->>'balance')::numeric<>120 then raise exception 'Payment did not reduce separate remuneration'; end if;
 if (select sum(case when kind='withdrawal' then -amount else amount end) from public.investments)<>1780 then raise exception 'Migration or payment changed investor balances'; end if;
end $$;
-- If legacy remuneration was already spent, preserve the real cash deficit.
-- Clamping it to zero would invent available investor cash.
rollback to before_migration;
update private.company_cash set balance=10 where id;
\ir ../../migrations/20261210101146_separate_remuneration_payments.sql
do $$ begin
 if public.available_cash()<>-135 then raise exception 'Migration manufactured cash by hiding an existing deficit'; end if;
 if (public.remuneration_distribution_status()->>'balance')::numeric<>145 then raise exception 'Deficit changed remuneration entitlement'; end if;
end $$;
rollback;
