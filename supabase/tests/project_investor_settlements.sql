-- Disposable database only. All fixtures and postings roll back.
begin;
insert into auth.users(id) values ('10000000-0000-0000-0000-000000000001');
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
insert into public.investors(id, first_name, last_name, inheritor_name) values
 ('10000000-0000-0000-0000-000000000011', 'Investor', 'A', 'Heir'),
 ('10000000-0000-0000-0000-000000000012', 'Investor', 'B', 'Heir'),
 ('10000000-0000-0000-0000-000000000013', 'Investor', 'C', 'Heir');
insert into public.partners(id, first_name, last_name, phone_number, inheritor_name, inheritor_phone_number) values ('10000000-0000-0000-0000-000000000031', 'Partner', 'A', '0700000000', 'Heir', '0700000001');
insert into public.investments(investor_id, amount, investment_date) values
 ('10000000-0000-0000-0000-000000000011', 200, current_date),
 ('10000000-0000-0000-0000-000000000012', 300, current_date),
 ('10000000-0000-0000-0000-000000000013', 500, current_date);
insert into public.projects(id, name, code_number, total_price, project_base, start_date) values
 ('10000000-0000-0000-0000-000000000021', 'Profit', 'SETTLE-PROFIT', 100, 'Murabeha', current_date),
 ('10000000-0000-0000-0000-000000000022', 'Loss', 'SETTLE-LOSS', 0, 'Murabeha', current_date),
 ('10000000-0000-0000-0000-000000000023', 'Insufficient', 'SETTLE-INSUFFICIENT', 0, 'Murabeha', current_date),
 ('10000000-0000-0000-0000-000000000024', 'Muzarebah', 'SETTLE-MUZAREBAH', 200, 'Muzarebah', current_date),
 ('10000000-0000-0000-0000-000000000025', 'Musharekah', 'SETTLE-MUSHAREKAH', 200, 'Musharekah', current_date),
 ('10000000-0000-0000-0000-000000000026', 'Tax', 'SETTLE-TAX', 100, 'Murabeha', current_date);
insert into public.project_partners(project_id, partner_id) values ('10000000-0000-0000-0000-000000000025', '10000000-0000-0000-0000-000000000031');
insert into public.project_expense_types(project_id, expense_type) select id, 'miscellaneous' from public.projects where code_number like 'SETTLE-%';
insert into public.project_expense_types(project_id, expense_type) values
 ('10000000-0000-0000-0000-000000000024', 'security'), ('10000000-0000-0000-0000-000000000026', 'tax');
insert into public.project_expenses(project_id, expense_type, expense_date, amount) values
 ('10000000-0000-0000-0000-000000000022', 'miscellaneous', current_date, 100),
 ('10000000-0000-0000-0000-000000000023', 'miscellaneous', current_date, 100),
 ('10000000-0000-0000-0000-000000000024', 'miscellaneous', current_date, 100),
 ('10000000-0000-0000-0000-000000000024', 'security', current_date, 100),
 ('10000000-0000-0000-0000-000000000025', 'miscellaneous', current_date, 60);
insert into public.project_expenses(project_id, expense_type, expense_date, amount, funding_partner_id) values
 ('10000000-0000-0000-0000-000000000025', 'miscellaneous', current_date, 40, '10000000-0000-0000-0000-000000000031');
insert into public.project_financial_settings(project_id, tax_percentage) values ('10000000-0000-0000-0000-000000000026', 10);
set local role authenticated;

do $$ declare preview jsonb; submitted jsonb; settled jsonb; balance numeric; begin
 preview := public.calculate_project_settlement('10000000-0000-0000-0000-000000000021');
 if (preview->>'investor_pool')::numeric <> 78 then raise exception 'Murabeha pool should be 78: %', preview; end if;
 if (preview->'rows'->0->>'allocation')::numeric <> 15.6 then raise exception 'A should receive 15.60'; end if;
 submitted := public.change_project_status('10000000-0000-0000-0000-000000000021', 'submitted', preview);
 if exists(select 1 from public.investments where settlement_project_id is not null) then raise exception 'Submission posted money'; end if;
 settled := public.change_project_status('10000000-0000-0000-0000-000000000021', 'completed', submitted);
 if settled->>'posted_at' is null then raise exception 'Missing posting timestamp'; end if;
 select sum(case when kind='withdrawal' then -amount else amount end) into balance from public.investments where investor_id='10000000-0000-0000-0000-000000000011';
 if balance <> 215.6 then raise exception 'Profit did not credit investor balance: %', balance; end if;
 if (select count(*) from public.investments where settlement_project_id='10000000-0000-0000-0000-000000000021') <> 3 then raise exception 'Expected exactly three ledger credits'; end if;
 perform public.change_project_status('10000000-0000-0000-0000-000000000021', 'completed', submitted);
 update public.projects set status='completed' where id='10000000-0000-0000-0000-000000000021';
 if (select count(*) from public.investments where settlement_project_id='10000000-0000-0000-0000-000000000021') <> 3 then raise exception 'Duplicate completion posted twice'; end if;
 if public.calculate_project_settlement('10000000-0000-0000-0000-000000000021') <> settled then raise exception 'Saved settlement changed'; end if;
 begin
   update public.investments set amount=1 where settlement_project_id='10000000-0000-0000-0000-000000000021';
   raise exception 'Expected permanent ledger guard';
 exception when raise_exception then if SQLERRM not like 'Project profit and loss entries are permanent%' then raise; end if; end;
 begin
   delete from public.investors where id='10000000-0000-0000-0000-000000000011';
   raise exception 'Expected investor delete guard';
 exception when raise_exception then if SQLERRM not like 'Project profit and loss entries are permanent%' then raise; end if; end;
 begin
   update public.projects set total_price=1 where id='10000000-0000-0000-0000-000000000021';
   raise exception 'Expected completed finances guard';
 exception when raise_exception then if SQLERRM not like 'Completed project finances are locked%' then raise; end if; end;
 begin
   insert into public.project_financial_settings(project_id) values ('10000000-0000-0000-0000-000000000021');
   raise exception 'Expected completed settings guard';
 exception when raise_exception then if SQLERRM not like 'Completed project finances are locked%' then raise; end if; end;
 begin
   insert into public.project_expenses(project_id, expense_type, expense_date, amount) values ('10000000-0000-0000-0000-000000000021', 'miscellaneous', current_date, 1);
   raise exception 'Expected completed expenses guard';
 exception when raise_exception then if SQLERRM not like 'Completed project finances are locked%' then raise; end if; end;
 begin
   delete from public.projects where id='10000000-0000-0000-0000-000000000021';
   raise exception 'Expected project deletion guard';
 exception when raise_exception then if SQLERRM <> 'A settled project cannot be deleted.' then raise; end if; end;
end $$;

do $$ declare preview jsonb; settled jsonb; balance numeric; begin
 preview := public.calculate_project_settlement('10000000-0000-0000-0000-000000000022');
 if (preview->>'investor_pool')::numeric <> -100 then raise exception 'Loss pool should be -100'; end if;
 preview := public.change_project_status('10000000-0000-0000-0000-000000000022', 'submitted', preview);
 settled := public.change_project_status('10000000-0000-0000-0000-000000000022', 'completed', preview);
 if (settled->'rows'->0->>'allocation')::numeric <> -20 then raise exception 'A loss should be -20'; end if;
 select sum(case when kind='withdrawal' then -amount else amount end) into balance from public.investments where investor_id='10000000-0000-0000-0000-000000000011';
 if balance <> 195.6 then raise exception 'Loss did not debit investor balance: %', balance; end if;
 if (select sum(amount) from public.investments where settlement_project_id='10000000-0000-0000-0000-000000000022' and kind='withdrawal') <> 100 then raise exception 'Loss postings must add up to 100'; end if;
end $$;

do $$ declare preview jsonb; begin
 preview := public.calculate_project_settlement('10000000-0000-0000-0000-000000000024');
 if (preview->>'investor_pool')::numeric <> 62.15 then raise exception 'Muzarebah guarantee/charity/remuneration mismatch: %', preview; end if;
 preview := public.calculate_project_settlement('10000000-0000-0000-0000-000000000025');
 if (preview->>'investor_pool')::numeric <> 46.80 then raise exception 'Musharekah investor pool must deduct charity/remuneration before excluding partner result'; end if;
 preview := public.calculate_project_settlement('10000000-0000-0000-0000-000000000026');
 if (preview->>'net_result')::numeric <> 90 or (preview->>'investor_pool')::numeric <> 70.2 then raise exception 'Tax/charity/remuneration mismatch'; end if;
 -- An expense changes the preview; the stale confirmation must fail.
 insert into public.project_expenses(project_id, expense_type, expense_date, amount) values ('10000000-0000-0000-0000-000000000026', 'miscellaneous', current_date, 1);
 begin
   perform public.change_project_status('10000000-0000-0000-0000-000000000026', 'submitted', preview);
   raise exception 'Expected stale preview rejection';
 exception when raise_exception then if SQLERRM <> 'The investor amounts have changed. Refresh the preview before continuing.' then raise; end if; end;
 if (select status from public.projects where id='10000000-0000-0000-0000-000000000026') <> 'in_progress' then raise exception 'Stale preview changed project status'; end if;
end $$;

do $$ declare preview jsonb; begin
 preview := public.calculate_project_settlement('10000000-0000-0000-0000-000000000023');
 perform public.change_project_status('10000000-0000-0000-0000-000000000023', 'submitted', preview);
 perform public.withdraw_investment('10000000-0000-0000-0000-000000000013', 440, current_date, 'Leave insufficient balance');
 preview := public.calculate_project_settlement('10000000-0000-0000-0000-000000000023');
 if (preview->'rows'->2->>'can_post')::boolean then raise exception 'Insufficient balance must be flagged'; end if;
 begin
   perform public.change_project_status('10000000-0000-0000-0000-000000000023', 'completed', preview);
   raise exception 'Expected insufficient balance rejection';
 exception when raise_exception then if SQLERRM not like 'Cannot complete:%insufficient balance%' then raise; end if; end;
 if (select status from public.projects where id='10000000-0000-0000-0000-000000000023') <> 'submitted' then raise exception 'Failed completion changed project status'; end if;
 if exists(select 1 from public.investments where settlement_project_id='10000000-0000-0000-0000-000000000023') then raise exception 'Failed completion posted partial entries'; end if;
 if has_function_privilege('authenticated', (select p.oid from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='private' and p.proname='post_project_settlement'), 'EXECUTE') then raise exception 'Private posting trigger exposed'; end if;
 if has_column_privilege('authenticated', 'public.investments', 'settlement_project_id', 'INSERT') then raise exception 'Client can forge settlement entries'; end if;
 if has_column_privilege('authenticated', 'public.projects', 'investor_settlement', 'UPDATE') then raise exception 'Client can overwrite settlement'; end if;
 if has_function_privilege('anon', 'public.change_project_status(uuid,text,jsonb)', 'EXECUTE') then raise exception 'Anonymous completion exposed'; end if;
end $$;
-- Browsers round recurring percentages. The opaque server token must survive
-- that round trip, while cent rounding still posts the complete 0.01 pool.
-- Add the fixture cash before reducing another deposit so cash stays funded.
update public.investments set amount=646.6 where investor_id='10000000-0000-0000-0000-000000000013' and settlement_project_id is null and kind='deposit';
update public.investments set amount=202.2 where investor_id='10000000-0000-0000-0000-000000000012' and settlement_project_id is null and kind='deposit';
do $$ declare pid uuid; preview jsonb; saved jsonb; begin
 insert into public.projects(name,code_number,total_price,project_base,start_date)
   values ('Thirds','SETTLE-THIRDS',0.01,'Murabeha',current_date) returning id into pid;
 insert into public.project_financial_settings(project_id,charity_percentage,investor_percentage) values (pid,0,0);
 preview := public.calculate_project_settlement(pid);
 preview := jsonb_set(preview,'{rows,0,percentage}','33.333333333333336'::jsonb);
 saved := public.change_project_status(pid,'submitted',preview);
 saved := public.change_project_status(pid,'completed',saved);
 if (select sum(amount) from public.investments where settlement_project_id=pid) <> 0.01 then raise exception 'Cent rounding lost money'; end if;
 if (saved->'rows'->0->>'allocation')::numeric <> 0.01 then raise exception 'Cent rounding tie was not deterministic'; end if;
end $$;
-- Complete Musharekah with deductions and retain the frozen result on retries.
do $$ declare pid uuid := '10000000-0000-0000-0000-000000000025'; preview jsonb; saved jsonb; begin
 preview := public.calculate_project_settlement(pid);
 saved := public.change_project_status(pid,'submitted',preview);
 saved := public.change_project_status(pid,'completed',saved);
 if (saved->>'investor_pool')::numeric <> 46.80 then raise exception 'Wrong net investor posting'; end if;
 if (select investor_remuneration from public.project_remuneration where project_id=pid) <> 19.50 then raise exception 'Musharekah remuneration was not recorded'; end if;
 if (saved->>'remuneration_separate')::numeric <> 19.50 then raise exception 'Remuneration must be separate from cash'; end if;
 if public.calculate_project_settlement(pid) <> saved then raise exception 'Frozen Musharekah settlement changed'; end if;
end $$;
reset role;
do $$ declare pid uuid := '10000000-0000-0000-0000-000000000025'; amount numeric; begin
 select investor_remuneration into amount from private.project_remuneration_amounts(pid,-100);
 if amount <> 0 then raise exception 'Loss must not earn remuneration'; end if;
 select investor_remuneration into amount from private.project_remuneration_amounts(pid,0);
 if amount <> 0 then raise exception 'Zero profit must not earn remuneration'; end if;
end $$;
rollback;
