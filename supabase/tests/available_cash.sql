-- Disposable database only. Fixtures and cash movements roll back.
begin;
insert into auth.users(id) values ('30000000-0000-0000-0000-000000000001');
select set_config('request.jwt.claim.sub', '30000000-0000-0000-0000-000000000001', true);
insert into public.investors(id, first_name, last_name, inheritor_name)
values ('30000000-0000-0000-0000-000000000011', 'Cash', 'Investor', 'Heir');
insert into public.projects(id, name, code_number, total_price, project_base, start_date)
values ('30000000-0000-0000-0000-000000000021', 'Cash test', 'CASH-TEST', 10000, 'Murabeha', current_date);
insert into public.project_expense_types(project_id, expense_type)
values ('30000000-0000-0000-0000-000000000021', 'miscellaneous'), ('30000000-0000-0000-0000-000000000021', 'tax');
  insert into public.projects(id, name, code_number, total_price, project_base, start_date)
    values ('30000000-0000-0000-0000-000000000022', 'Cash loss', 'CASH-LOSS', 400, 'Murabeha', current_date);
  insert into public.project_expense_types(project_id, expense_type)
    values ('30000000-0000-0000-0000-000000000022', 'miscellaneous');
set local role authenticated;
do $$ declare initial numeric; expense uuid; deposit uuid; preview jsonb; begin
  initial := public.available_cash();
  insert into public.investments(investor_id, amount, investment_date)
    values ('30000000-0000-0000-0000-000000000011', 1000, current_date) returning id into deposit;
  if public.available_cash() <> initial + 1000 then raise exception 'Deposit did not add cash'; end if;
  insert into public.project_expenses(project_id, expense_type, expense_date, amount)
    values ('30000000-0000-0000-0000-000000000021', 'miscellaneous', current_date, 600) returning id into expense;
  if public.available_cash() <> initial + 400 then raise exception 'Expense did not deduct cash'; end if;
  insert into public.project_financial_settings(project_id, tax_percentage)
    values ('30000000-0000-0000-0000-000000000021', 90);
  if public.available_cash() <> initial + 400 then raise exception 'Tax changed cash'; end if;
  begin
    perform public.withdraw_investment('30000000-0000-0000-0000-000000000011', 401, current_date, 'Over cash');
    raise exception 'Expected withdrawal cash guard';
  exception when raise_exception then if SQLERRM not like 'Insufficient existing cash%' then raise; end if; end;
  begin
    insert into public.project_expenses(project_id, expense_type, expense_date, amount)
      values ('30000000-0000-0000-0000-000000000021', 'miscellaneous', current_date, 401);
    raise exception 'Expected expense cash guard';
  exception when raise_exception then if SQLERRM not like 'Insufficient existing cash%' then raise; end if; end;
  begin
    update public.investments set amount = 500 where id = deposit;
    raise exception 'Expected deposit edit cash guard';
  exception when raise_exception then if SQLERRM not like 'Insufficient existing cash%' then raise; end if; end;
  update public.project_expenses set amount = 500 where id = expense;
  if public.available_cash() <> initial + 500 then raise exception 'Expense edit did not refund difference'; end if;
  perform public.withdraw_investment('30000000-0000-0000-0000-000000000011', 500, current_date, 'Exact cash');
  if public.available_cash() <> initial then raise exception 'Exact withdrawal failed'; end if;
  delete from public.project_expenses where id = expense;
  if public.available_cash() <> initial + 500 then raise exception 'Expense deletion did not refund'; end if;

  preview := public.calculate_project_settlement('30000000-0000-0000-0000-000000000021');
  perform public.change_project_status('30000000-0000-0000-0000-000000000021', 'submitted', preview);
  preview := public.calculate_project_settlement('30000000-0000-0000-0000-000000000021');
  perform public.change_project_status('30000000-0000-0000-0000-000000000021', 'completed', preview);
  if public.available_cash() <> initial + 1280 then raise exception 'Completion did not return investor profit'; end if;
  perform public.change_project_status('30000000-0000-0000-0000-000000000021', 'completed', preview);
  if public.available_cash() <> initial + 1280 then raise exception 'Repeated completion returned cash twice'; end if;
  insert into public.project_expenses(project_id, expense_type, amount, expense_date)
    values ('30000000-0000-0000-0000-000000000022', 'miscellaneous', 600, current_date);
  if public.available_cash() <> initial + 680 then raise exception 'Loss project spending did not reduce cash'; end if;
  preview := public.calculate_project_settlement('30000000-0000-0000-0000-000000000022');
  perform public.change_project_status('30000000-0000-0000-0000-000000000022', 'submitted', preview);
  if public.available_cash() <> initial + 680 then raise exception 'Submission returned cash'; end if;
  if public.project_completion_cash('30000000-0000-0000-0000-000000000022') <> 400 then raise exception 'Wrong loss cash preview'; end if;
  preview := public.calculate_project_settlement('30000000-0000-0000-0000-000000000022');
  preview := public.change_project_status('30000000-0000-0000-0000-000000000022', 'completed', preview);
  if (preview->>'cash_return')::numeric <> 400 or public.available_cash() <> initial + 1080 then raise exception 'Loss did not return remaining principal'; end if;
  if (select sum(case when kind='withdrawal' then -amount else amount end) from public.investments where investor_id='30000000-0000-0000-0000-000000000011') <> 1080 then raise exception 'Investor principal was double credited or loss was not posted'; end if;
  if has_function_privilege('anon', 'public.available_cash()', 'EXECUTE') then raise exception 'Cash exposed to anonymous users'; end if;
end $$;
reset role;
do $$ begin
  if has_table_privilege('authenticated', 'private.company_cash', 'UPDATE') then raise exception 'Cash is client writable'; end if;
end $$;
rollback;
