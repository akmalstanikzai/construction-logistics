-- Disposable database only. All fixture cash and ledger changes roll back.
begin;
insert into auth.users(id) values ('50000000-0000-0000-0000-000000000001');
select set_config('request.jwt.claim.sub', '50000000-0000-0000-0000-000000000001', true);
insert into public.investors(id, first_name, last_name, inheritor_name)
 values ('50000000-0000-0000-0000-000000000011', 'Installment', 'Investor', 'Heir');
insert into public.investments(investor_id, amount, investment_date)
 values ('50000000-0000-0000-0000-000000000011', 1000, current_date);
insert into public.projects(id, name, code_number, total_price, project_base, start_date) values
 ('50000000-0000-0000-0000-000000000021', 'Partial receipts', 'RECEIPT-PARTIAL', 1000, 'Murabeha', current_date),
 ('50000000-0000-0000-0000-000000000022', 'Full receipts', 'RECEIPT-FULL', 1000, 'Murabeha', current_date),
 ('50000000-0000-0000-0000-000000000023', 'Loss receipts', 'RECEIPT-LOSS', 400, 'Murabeha', current_date),
 ('50000000-0000-0000-0000-000000000024', 'Cash spending', 'RECEIPT-SPENDING', 0, 'Murabeha', current_date);
insert into public.project_expense_types(project_id, expense_type)
 values ('50000000-0000-0000-0000-000000000021', 'miscellaneous'),
 ('50000000-0000-0000-0000-000000000023', 'miscellaneous'),
 ('50000000-0000-0000-0000-000000000024', 'miscellaneous');
set local role authenticated;
do $$ declare initial numeric; preview jsonb; saved jsonb; before_completion numeric; expense_id uuid; begin
 initial := public.available_cash();
 begin
  perform public.record_project_installment('50000000-0000-0000-0000-000000000031', '50000000-0000-0000-0000-000000000021', 200, current_date, 'Too early');
  raise exception 'Expected submitted status guard';
 exception when raise_exception then if SQLERRM not like 'Installments can only%' then raise; end if; end;
 insert into public.project_expenses(project_id, expense_type, amount, expense_date)
 values ('50000000-0000-0000-0000-000000000021', 'miscellaneous', 600, current_date);
 preview := public.calculate_project_settlement('50000000-0000-0000-0000-000000000021');
 perform public.change_project_status('50000000-0000-0000-0000-000000000021', 'submitted', preview);
 perform public.record_project_installment('50000000-0000-0000-0000-000000000031', '50000000-0000-0000-0000-000000000021', 200, current_date, 'First');
 perform public.record_project_installment('50000000-0000-0000-0000-000000000031', '50000000-0000-0000-0000-000000000021', 200, current_date, 'First');
 perform public.record_project_installment('50000000-0000-0000-0000-000000000032', '50000000-0000-0000-0000-000000000021', 300, current_date, 'Second');
 if public.available_cash() <> initial - 100 then raise exception 'Multiple receipts or retry credited wrong cash'; end if;
 if (select count(*) from public.investments) <> 1 then raise exception 'Installments changed investor balances'; end if;
 if (select sum(amount) from public.project_installments) <> 500 then raise exception 'Wrong installment total'; end if;
 begin
  perform public.record_project_installment('50000000-0000-0000-0000-000000000033', '50000000-0000-0000-0000-000000000021', 501, current_date, 'Overpayment');
  raise exception 'Expected remaining amount guard';
 exception when raise_exception then if SQLERRM not like 'Installment exceeds%' then raise; end if; end;
 begin
  update public.projects set total_price = 499 where id='50000000-0000-0000-0000-000000000021';
  raise exception 'Expected project price guard';
 exception when raise_exception then if SQLERRM not like 'Project total cannot%' then raise; end if; end;
 begin
  perform public.record_project_installment('50000000-0000-0000-0000-000000000033', '50000000-0000-0000-0000-000000000021', 1, current_date + 1, 'Future');
  raise exception 'Expected future date guard';
 exception when raise_exception then if SQLERRM not like 'The receipt date cannot%' then raise; end if; end;
 if public.project_completion_cash('50000000-0000-0000-0000-000000000021') <> 412 then raise exception 'Completion preview did not subtract receipts'; end if;
 preview := public.calculate_project_settlement('50000000-0000-0000-0000-000000000021');
 saved := public.change_project_status('50000000-0000-0000-0000-000000000021', 'completed', preview);
 if (saved->>'cash_return')::numeric <> 412 or (saved->>'installments_received')::numeric <> 500 then raise exception 'Missing receipt reconciliation'; end if;
 if public.available_cash() <> initial + 312 then raise exception 'Completion counted cash twice'; end if;
 perform public.change_project_status('50000000-0000-0000-0000-000000000021', 'completed', preview);
 if public.available_cash() <> initial + 312 then raise exception 'Repeat completion counted cash twice'; end if;
 begin
  perform public.record_project_installment('50000000-0000-0000-0000-000000000033', '50000000-0000-0000-0000-000000000021', 1, current_date, 'After completion');
  raise exception 'Expected completed receipt guard';
 exception when raise_exception then if SQLERRM not like 'Installments can only%' then raise; end if; end;
 -- Receiving the gross project price must still allocate non-investor shares once.
 preview := public.calculate_project_settlement('50000000-0000-0000-0000-000000000022');
 perform public.change_project_status('50000000-0000-0000-0000-000000000022', 'submitted', preview);
 perform public.record_project_installment('50000000-0000-0000-0000-000000000034', '50000000-0000-0000-0000-000000000022', 1000, current_date, 'Full gross price');
 before_completion := public.available_cash();
 if public.project_completion_cash('50000000-0000-0000-0000-000000000022') <> -220 then raise exception 'Wrong full-payment adjustment'; end if;
 preview := public.calculate_project_settlement('50000000-0000-0000-0000-000000000022');
 insert into public.project_expenses(project_id,expense_type,amount,expense_date)
 values ('50000000-0000-0000-0000-000000000024','miscellaneous',before_completion,current_date) returning id into expense_id;
 begin
  perform public.change_project_status('50000000-0000-0000-0000-000000000022', 'completed', preview);
  raise exception 'Expected settlement cash guard';
 exception when raise_exception then if SQLERRM not like 'Insufficient cash to settle%' then raise; end if; end;
 if public.available_cash() <> 0 then raise exception 'Failed completion changed cash'; end if;
 if exists(select 1 from public.investments where settlement_project_id='50000000-0000-0000-0000-000000000022') then raise exception 'Failed completion posted investor profit'; end if;
 delete from public.project_expenses where id=expense_id;
 perform public.change_project_status('50000000-0000-0000-0000-000000000022', 'completed', preview);
 if public.available_cash() <> before_completion - 220 then raise exception 'Gross receipts were not reconciled'; end if;
 if (select sum(case when kind='withdrawal' then -amount else amount end) from public.investments) <> 2092 then raise exception 'Wrong investor final balance'; end if;
 insert into public.project_expenses(project_id,expense_type,amount,expense_date)
 values ('50000000-0000-0000-0000-000000000023','miscellaneous',600,current_date);
 preview := public.calculate_project_settlement('50000000-0000-0000-0000-000000000023');
 perform public.change_project_status('50000000-0000-0000-0000-000000000023', 'submitted', preview);
 perform public.record_project_installment('50000000-0000-0000-0000-000000000035','50000000-0000-0000-0000-000000000023',200,current_date,'Loss recovery');
 preview := public.calculate_project_settlement('50000000-0000-0000-0000-000000000023');
 saved := public.change_project_status('50000000-0000-0000-0000-000000000023', 'completed', preview);
 if (saved->>'cash_return')::numeric <> 200 or public.available_cash() <> initial + 892 then raise exception 'Loss installment reconciliation failed'; end if;
 if (select sum(case when kind='withdrawal' then -amount else amount end) from public.investments) <> 1892 then raise exception 'Loss not reflected in investor balance'; end if;
 if has_table_privilege('authenticated', 'public.project_installments', 'UPDATE') or has_table_privilege('authenticated', 'public.project_installments', 'DELETE') then raise exception 'Receipts should be permanent'; end if;
 if has_function_privilege('anon', 'public.record_project_installment(uuid,uuid,numeric,date,text)', 'EXECUTE') then raise exception 'Receipt RPC exposed to anonymous users'; end if;
end $$;
rollback;
