-- Disposable database only. All cash, expense and completion changes roll back.
begin;
insert into auth.users(id) values ('a0000000-0000-0000-0000-000000000001');
select set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-000000000001',true);
insert into public.investors(id,first_name,last_name,inheritor_name) values ('a0000000-0000-0000-0000-000000000011','Investor','Cash','Heir');
insert into public.partners(id,first_name,last_name,phone_number,inheritor_name,inheritor_phone_number)
 values ('a0000000-0000-0000-0000-000000000012','Partner','Cash','0700000001','Heir','0700000002');
insert into public.projects(id,name,code_number,total_price,project_base,start_date) values
 ('a0000000-0000-0000-0000-000000000021','Shared profit','CASH-PARTNER-PROFIT',1000,'Musharekah',current_date),
 ('a0000000-0000-0000-0000-000000000022','Shared loss','CASH-PARTNER-LOSS',0,'Musharekah',current_date),
 ('a0000000-0000-0000-0000-000000000023','Partner only','CASH-PARTNER-ONLY',5000,'Musharekah',current_date),
 ('a0000000-0000-0000-0000-000000000024','Other base','CASH-PARTNER-INVALID',5000,'Murabeha',current_date);
insert into public.project_partners(project_id,partner_id) select id,'a0000000-0000-0000-0000-000000000012' from public.projects where project_base='Musharekah';
insert into public.project_expense_types(project_id,expense_type) select id,'miscellaneous' from public.projects where code_number like 'CASH-PARTNER-%';
set local role authenticated;
do $$ declare expense uuid; preview jsonb; saved jsonb; begin
 if public.available_cash()<>0 then raise exception 'Use a clean disposable database'; end if;
 insert into public.project_expenses(project_id,expense_type,expense_date,amount,funding_partner_id)
 values('a0000000-0000-0000-0000-000000000021','miscellaneous',current_date,1000,'a0000000-0000-0000-0000-000000000012') returning id into expense;
 update public.project_expenses set amount=5000 where id=expense;
 if public.available_cash()<>0 then raise exception 'Partner expenses affected zero cash'; end if;
 begin
  update public.project_expenses set funding_partner_id=null where id=expense;
  raise exception 'Expected funding switch cash limit';
 exception when raise_exception then if SQLERRM not like 'Insufficient existing cash%' then raise; end if; end;
 if (select funding_partner_id from public.project_expenses where id=expense) is null then raise exception 'Failed switch changed funding'; end if;
 insert into public.investments(investor_id,amount,investment_date) values('a0000000-0000-0000-0000-000000000011',200,current_date);
 update public.project_expenses set amount=150 where id=expense;
 update public.project_expenses set funding_partner_id=null where id=expense;
 if public.available_cash()<>50 then raise exception 'Switch to investor did not charge full amount'; end if;
 update public.project_expenses set funding_partner_id='a0000000-0000-0000-0000-000000000012' where id=expense;
 if public.available_cash()<>200 then raise exception 'Switch to partner did not refund investor cash'; end if;
 delete from public.project_expenses where id=expense;
 if public.available_cash()<>200 then raise exception 'Deleting partner expense changed cash'; end if;
 begin
  insert into public.project_expenses(project_id,expense_type,expense_date,amount)
  values('a0000000-0000-0000-0000-000000000021','miscellaneous',current_date,201);
  raise exception 'Expected investor cash guard';
 exception when raise_exception then if SQLERRM not like 'Insufficient existing cash%' then raise; end if; end;
 insert into public.project_expenses(project_id,expense_type,expense_date,amount) values('a0000000-0000-0000-0000-000000000021','miscellaneous',current_date,200);
 insert into public.project_expenses(project_id,expense_type,expense_date,amount,funding_partner_id)
 values('a0000000-0000-0000-0000-000000000021','miscellaneous',current_date,300,'a0000000-0000-0000-0000-000000000012');
 if public.available_cash()<>0 then raise exception 'Partner funding used investor cash'; end if;
 preview:=public.calculate_project_settlement('a0000000-0000-0000-0000-000000000021');
 if (preview->>'net_result')::numeric<>500 or (preview->>'investor_pool')::numeric<>200 then raise exception 'Partner expenses must still count in profit and funding shares'; end if;
 perform public.change_project_status('a0000000-0000-0000-0000-000000000021','submitted',preview);
 perform public.record_project_installment('a0000000-0000-0000-0000-000000000031','a0000000-0000-0000-0000-000000000021',100,current_date,'First receipt');
 if public.project_completion_cash('a0000000-0000-0000-0000-000000000021')<>300 then raise exception 'Completion preview included partner principal'; end if;
 saved:=public.change_project_status('a0000000-0000-0000-0000-000000000021','completed',preview);
 if (saved->>'cash_return')::numeric<>300 or public.available_cash()<>400 then raise exception 'Completion returned partner principal to investors'; end if;
 perform public.change_project_status('a0000000-0000-0000-0000-000000000021','completed',preview);
 if public.available_cash()<>400 then raise exception 'Repeat completion returned cash again'; end if;
 insert into public.project_expenses(project_id,expense_type,expense_date,amount)
 values('a0000000-0000-0000-0000-000000000022','miscellaneous',current_date,200);
 insert into public.project_expenses(project_id,expense_type,expense_date,amount,funding_partner_id)
 values('a0000000-0000-0000-0000-000000000022','miscellaneous',current_date,300,'a0000000-0000-0000-0000-000000000012');
 preview:=public.calculate_project_settlement('a0000000-0000-0000-0000-000000000022');
 perform public.change_project_status('a0000000-0000-0000-0000-000000000022','submitted',preview);
 saved:=public.change_project_status('a0000000-0000-0000-0000-000000000022','completed',preview);
 if (saved->>'cash_return')::numeric<>0 or public.available_cash()<>200 then raise exception 'Loss settlement included partner cash'; end if;
 insert into public.project_expenses(project_id,expense_type,expense_date,amount,funding_partner_id)
 values('a0000000-0000-0000-0000-000000000023','miscellaneous',current_date,5000,'a0000000-0000-0000-0000-000000000012');
 preview:=public.calculate_project_settlement('a0000000-0000-0000-0000-000000000023');
 perform public.change_project_status('a0000000-0000-0000-0000-000000000023','submitted',preview);
 saved:=public.change_project_status('a0000000-0000-0000-0000-000000000023','completed',preview);
 if public.available_cash()<>200 or (saved->>'cash_return')::numeric<>0 then raise exception 'Partner-only project changed company cash'; end if;
 begin
  insert into public.project_expenses(project_id,expense_type,expense_date,amount,funding_partner_id)
  values('a0000000-0000-0000-0000-000000000024','miscellaneous',current_date,1,'a0000000-0000-0000-0000-000000000012');
  raise exception 'Expected project base funding guard';
 exception when raise_exception then if SQLERRM not like 'Partner funding is only%' then raise; end if; end;
end $$;
rollback;
