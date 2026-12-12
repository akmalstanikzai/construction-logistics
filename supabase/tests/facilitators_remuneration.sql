-- Disposable database only. All fixture records, cash, and accruals roll back.
begin;
insert into auth.users(id) values ('70000000-0000-0000-0000-000000000001');
select set_config('request.jwt.claim.sub','70000000-0000-0000-0000-000000000001',true);
insert into public.facilitators(id,first_name,last_name,phone_number,inheritor_name,inheritor_phone_number) values
 ('70000000-0000-0000-0000-000000000011','Same','Name','0700000001','Heir','0700000002'),
 ('70000000-0000-0000-0000-000000000012','Same','Name','0700000003','Heir','0700000004'),
 ('70000000-0000-0000-0000-000000000013','Unused','Facilitator','0700000005','Heir','0700000006');
insert into public.projects(id,name,code_number,total_price,project_base,start_date) values
 ('70000000-0000-0000-0000-000000000021','Murabeha remuneration','REM-MURABEHA',100,'Murabeha',current_date),
 ('70000000-0000-0000-0000-000000000022','Muzarebah remuneration','REM-MUZAREBAH',200,'Muzarebah',current_date),
 ('70000000-0000-0000-0000-000000000023','Loss remuneration','REM-LOSS',0,'Murabeha',current_date),
 ('70000000-0000-0000-0000-000000000024','Custom remuneration','REM-CUSTOM',1000,'Muzarebah',current_date),
 ('70000000-0000-0000-0000-000000000025','Musharekah remuneration','REM-MUSHAREKAH',100,'Musharekah',current_date);
insert into public.project_expense_types(project_id,expense_type)
 select id,'miscellaneous' from public.projects where code_number like 'REM-%';
insert into public.project_expense_types(project_id,expense_type) values
 ('70000000-0000-0000-0000-000000000022','security'),('70000000-0000-0000-0000-000000000024','security');
insert into public.project_financial_settings(project_id,charity_percentage,investor_percentage,company_charity_percentage,company_remuneration_percentage)
 values ('70000000-0000-0000-0000-000000000024',10,25,5,30);
set local role authenticated;
do $$ declare inv uuid; second_inv uuid; preview jsonb; row record; before_cash numeric; before_balance numeric; balances jsonb; begin
 select investor_id into inv from public.create_investor_with_registered_facilitator('Investor','One',array['0700000010'],'Heir',array['0700000011'],1000,current_date,'Initial','70000000-0000-0000-0000-000000000011');
 select investor_id into second_inv from public.create_investor_with_registered_facilitator('Investor','Two',array['0700000012'],'Heir',array['0700000013'],null,null,'','70000000-0000-0000-0000-000000000012');
 insert into public.investments(investor_id,amount,investment_date) values (inv,100,current_date);
 perform public.withdraw_investment(inv,100,current_date,'Withdrawal');
 select * into row from public.facilitator_investment_totals() where facilitator_id='70000000-0000-0000-0000-000000000011';
 if row.investment_brought<>1100 or row.withdrawn<>100 or row.investment_balance<>1000 or row.investor_count<>1 then raise exception 'Incorrect facilitator totals: %',row; end if;
 select * into row from public.facilitator_investment_totals() where facilitator_id='70000000-0000-0000-0000-000000000012';
 if row.investment_brought<>0 or row.investor_count<>1 then raise exception 'Names were used instead of facilitator IDs'; end if;
 select * into row from public.facilitator_investment_totals() where facilitator_id='70000000-0000-0000-0000-000000000013';
 if row.investor_count<>0 or row.investment_balance<>0 then raise exception 'Unused facilitator should have zero totals'; end if;
 begin
  delete from public.facilitators where id='70000000-0000-0000-0000-000000000011';
  raise exception 'Expected linked facilitator deletion guard';
 exception when foreign_key_violation or restrict_violation then null; end;
 preview:=public.calculate_project_settlement('70000000-0000-0000-0000-000000000021');
 perform public.change_project_status('70000000-0000-0000-0000-000000000021','submitted',preview);
 if exists(select 1 from public.project_remuneration) then raise exception 'Submission accrued remuneration'; end if;
 perform public.change_project_status('70000000-0000-0000-0000-000000000021','completed',preview);
 select * into row from public.project_remuneration where project_id='70000000-0000-0000-0000-000000000021';
 if row.investor_remuneration<>19.5 or row.company_remuneration<>0 then raise exception 'Incorrect Murabeha remuneration'; end if;
 perform public.change_project_status('70000000-0000-0000-0000-000000000021','completed',preview);
 if (select count(*) from public.project_remuneration)<>1 then raise exception 'Duplicate remuneration'; end if;
 select * into row from public.facilitator_investment_totals() where facilitator_id='70000000-0000-0000-0000-000000000011';
 if row.investment_brought<>1100 or row.investment_balance<>1078 then raise exception 'Profit counted as investment introduced'; end if;
 insert into public.project_expenses(project_id,expense_type,amount,expense_date) values
 ('70000000-0000-0000-0000-000000000022','miscellaneous',100,current_date),
 ('70000000-0000-0000-0000-000000000022','security',100,current_date),
 ('70000000-0000-0000-0000-000000000023','miscellaneous',100,current_date),
 ('70000000-0000-0000-0000-000000000024','miscellaneous',200,current_date),
 ('70000000-0000-0000-0000-000000000024','security',100,current_date),
 ('70000000-0000-0000-0000-000000000025','miscellaneous',10,current_date);
 preview:=public.calculate_project_settlement('70000000-0000-0000-0000-000000000022');
 perform public.change_project_status('70000000-0000-0000-0000-000000000022','submitted',preview);
 perform public.change_project_status('70000000-0000-0000-0000-000000000022','completed',preview);
 select * into row from public.project_remuneration where project_id='70000000-0000-0000-0000-000000000022';
 if row.investor_remuneration<>10.97 or row.company_remuneration<>3.66 then raise exception 'Incorrect Muzarebah remuneration: %',row; end if;
 preview:=public.calculate_project_settlement('70000000-0000-0000-0000-000000000023');
 perform public.change_project_status('70000000-0000-0000-0000-000000000023','submitted',preview);
 perform public.change_project_status('70000000-0000-0000-0000-000000000023','completed',preview);
 select * into row from public.project_remuneration where project_id='70000000-0000-0000-0000-000000000023';
 if row.investor_remuneration<>0 or row.company_remuneration<>0 then raise exception 'Loss accrued remuneration'; end if;
 preview:=public.calculate_project_settlement('70000000-0000-0000-0000-000000000024');
 perform public.change_project_status('70000000-0000-0000-0000-000000000024','submitted',preview);
 perform public.change_project_status('70000000-0000-0000-0000-000000000024','completed',preview);
 select * into row from public.project_remuneration where project_id='70000000-0000-0000-0000-000000000024';
 if row.investor_remuneration<>120 or row.company_remuneration<>76 then raise exception 'Incorrect custom remuneration: %',row; end if;
 preview:=public.calculate_project_settlement('70000000-0000-0000-0000-000000000025');
 perform public.change_project_status('70000000-0000-0000-0000-000000000025','submitted',preview);
 perform public.change_project_status('70000000-0000-0000-0000-000000000025','completed',preview);
 select * into row from public.project_remuneration where project_id='70000000-0000-0000-0000-000000000025';
 if row.investor_remuneration is distinct from 17.55 or row.company_remuneration is distinct from 0 then raise exception 'Musharekah remuneration missing or incorrect: %',row; end if;
 balances:=public.remuneration_balance();
 if (balances->>'investor_remuneration')::numeric<>168.02 or (balances->>'company_remuneration')::numeric<>79.66 or (balances->>'total')::numeric<>247.68 or (balances->>'project_count')::int<>5 then raise exception 'Wrong remuneration aggregate: %',balances; end if;
 -- These are the exact RPCs used by the Remuneration page. All three
 -- project types must appear in earned, unallocated, and distributable totals.
 balances:=public.remuneration_distribution_status();
 if (balances->>'earned')::numeric<>247.68 or (balances->>'balance')::numeric<>247.68
  or (balances->>'unallocated')::numeric<>247.68 then raise exception 'Completed remuneration missing from page balances: %',balances; end if;
 perform public.save_remuneration_split(40,60);
 balances:=public.remuneration_distribution_status();
 if (balances->>'earned')::numeric<>247.68 or (balances->>'balance')::numeric<>247.68
  or (balances->>'unallocated')::numeric<>0
  or (balances->'company'->>'earned')::numeric<>99.07
  or (select sum((value->>'earned')::numeric) from jsonb_array_elements(balances->'facilitators'))<>148.61
 then raise exception 'Completed earnings did not reach recipient remuneration: %',balances; end if;
 -- Changing the linked facilitator reattributes linked investor totals, not cash.
 before_cash:=public.available_cash();
 select investment_balance into before_balance from public.facilitator_investment_totals() where facilitator_id='70000000-0000-0000-0000-000000000011';
 perform public.update_investor_with_registered_facilitator(inv,'Investor','One',array['0700000010'],'Heir',array['0700000011'],'70000000-0000-0000-0000-000000000012',false);
 select * into row from public.facilitator_investment_totals() where facilitator_id='70000000-0000-0000-0000-000000000012';
 if row.investor_count<>2 or row.investment_brought<>1100 or row.investment_balance<>before_balance or public.available_cash()<>before_cash then raise exception 'Facilitator relinking changed money'; end if;
 update public.investors set facilitator_id=null,investment_facilitator='Legacy name' where id=second_inv;
 perform public.update_investor_with_registered_facilitator(second_inv,'Investor','Two',array['0700000012'],'Heir',array['0700000013'],null,true);
 if (select investment_facilitator from public.investors where id=second_inv)<>'Legacy name' then raise exception 'Legacy facilitator name lost'; end if;
 if has_table_privilege('authenticated','public.project_remuneration','INSERT') or has_table_privilege('authenticated','public.project_remuneration','UPDATE') or has_table_privilege('authenticated','public.project_remuneration','DELETE') then raise exception 'Remuneration is client writable'; end if;
 if has_function_privilege('anon','public.facilitator_investment_totals()','EXECUTE') then raise exception 'Anonymous access to totals'; end if;
end $$;
rollback;
