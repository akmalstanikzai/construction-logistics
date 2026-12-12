-- Disposable database only. Payments reduce remuneration only; fixtures roll back.
begin;
insert into auth.users(id) values ('90000000-0000-0000-0000-000000000001');
select set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000001',true);
insert into public.facilitators(id,first_name,last_name,phone_number,inheritor_name,inheritor_phone_number) values
 ('90000000-0000-0000-0000-000000000011','Facilitator','One','0700000001','Heir','0700000002'),
 ('90000000-0000-0000-0000-000000000012','Facilitator','Two','0700000003','Heir','0700000004');
insert into public.projects(id,name,code_number,total_price,project_base,start_date) values
 ('90000000-0000-0000-0000-000000000021','Existing earnings','SPLIT-OLD',1000,'Murabeha',current_date),
 ('90000000-0000-0000-0000-000000000022','Future earnings','SPLIT-NEW',1000,'Murabeha',current_date),
 ('90000000-0000-0000-0000-000000000023','Cent rounding','SPLIT-ROUND',0.15,'Murabeha',current_date),
 ('90000000-0000-0000-0000-000000000024','No linked investment','SPLIT-UNALLOCATED',0.15,'Murabeha',current_date),
 ('90000000-0000-0000-0000-000000000025','Spend available cash','SPLIT-SPEND',0,'Murabeha',current_date);
insert into public.project_expense_types(project_id,expense_type) values ('90000000-0000-0000-0000-000000000025','miscellaneous');
set local role authenticated;
do $$ declare inv1 uuid; inv2 uuid; preview jsonb; state jsonb; before_cash numeric; item record; expense_id uuid; begin
 select investor_id into inv1 from public.create_investor_with_registered_facilitator('Investor','One',array['0700000011'],'Heir',array['0700000012'],1000,current_date,'','90000000-0000-0000-0000-000000000011');
 select investor_id into inv2 from public.create_investor_with_registered_facilitator('Investor','Two',array['0700000013'],'Heir',array['0700000014'],3000,current_date,'','90000000-0000-0000-0000-000000000012');
 preview:=public.calculate_project_settlement('90000000-0000-0000-0000-000000000021');
 perform public.change_project_status('90000000-0000-0000-0000-000000000021','submitted',preview);
 perform public.change_project_status('90000000-0000-0000-0000-000000000021','completed',preview);
 if public.available_cash()<>4780 then raise exception 'Completion mixed remuneration into cash'; end if;
 if (public.remuneration_distribution_status()->>'unallocated')::numeric<>195 then raise exception 'Unconfigured earnings should be unallocated'; end if;
 begin
  perform public.save_remuneration_split(60,50);
  raise exception 'Expected percentage validation';
 exception when raise_exception then if SQLERRM not like 'Manager and facilitator percentages%' then raise; end if; end;
 before_cash:=public.available_cash();
 update public.investors set facilitator_id='90000000-0000-0000-0000-000000000012' where id=inv1;
 begin
  delete from public.facilitators where id='90000000-0000-0000-0000-000000000011';
  raise exception 'Expected saved recipient guard';
 exception when raise_exception then
  if SQLERRM <> 'Facilitators with saved remuneration shares cannot be deleted.' then raise; end if;
 end;
 update public.investors set facilitator_id='90000000-0000-0000-0000-000000000011' where id=inv1;
 perform public.save_remuneration_split(40,60);
 if public.available_cash()<>before_cash then raise exception 'Saving percentages changed cash'; end if;
 state:=public.remuneration_distribution_status();
 if (state->'company'->>'balance')::numeric<>78 or (state->>'unallocated')::numeric<>0 then raise exception 'Initial split did not allocate existing remuneration'; end if;
 if (select amount from public.remuneration_allocations where facilitator_id='90000000-0000-0000-0000-000000000011')<>29.25 then raise exception 'First facilitator should have 25 percent of pool'; end if;
 if (select amount from public.remuneration_allocations where facilitator_id='90000000-0000-0000-0000-000000000012')<>87.75 then raise exception 'Second facilitator should have 75 percent of pool'; end if;
 perform public.pay_remuneration('90000000-0000-0000-0000-000000000031','company',null,50,current_date,'Company withdrawal');
 perform public.pay_remuneration('90000000-0000-0000-0000-000000000031','company',null,50,current_date,'Company withdrawal');
 perform public.pay_remuneration('90000000-0000-0000-0000-000000000032','facilitator','90000000-0000-0000-0000-000000000011',29.25,current_date,'Facilitator withdrawal');
 if (select sum(case when kind='withdrawal' then -amount else amount end) from public.investments)<>4780 then raise exception 'Remuneration payment changed investor balances'; end if;
 if public.available_cash()<>4780 then raise exception 'Withdrawal or retry changed wrong cash'; end if;
 perform public.withdraw_remuneration('90000000-0000-0000-0000-000000000031','company',null,50,current_date,'Company withdrawal');
 if public.available_cash()<>4780 then raise exception 'Legacy endpoint changed cash'; end if;
 if (select count(*) from public.remuneration_withdrawals)<>2 then raise exception 'Withdrawal retry duplicated history'; end if;
 begin
  perform public.pay_remuneration('90000000-0000-0000-0000-000000000031','company',null,51,current_date,'Company withdrawal');
  raise exception 'Expected payment ID mismatch';
 exception when raise_exception then if SQLERRM not like 'This payment ID%' then raise; end if; end;
 begin
  perform public.pay_remuneration('90000000-0000-0000-0000-000000000033','facilitator','90000000-0000-0000-0000-000000000011',0.01,current_date,'Over balance');
  raise exception 'Expected recipient balance guard';
 exception when raise_exception then if SQLERRM not like 'Payment exceeds this recipient%' then raise; end if; end;
 -- Changing percentages and introduced investments must never rewrite prior shares.
 perform public.save_remuneration_split(60,40);
 insert into public.investments(investor_id,amount,investment_date) values(inv1,1000,current_date);
 if (select amount from public.remuneration_allocations where facilitator_id='90000000-0000-0000-0000-000000000011')<>29.25 then raise exception 'Old share changed with settings or investments'; end if;
 preview:=public.calculate_project_settlement('90000000-0000-0000-0000-000000000022');
 perform public.change_project_status('90000000-0000-0000-0000-000000000022','submitted',preview);
 perform public.change_project_status('90000000-0000-0000-0000-000000000022','completed',preview);
 perform public.change_project_status('90000000-0000-0000-0000-000000000022','completed',preview);
 if (select amount from public.remuneration_allocations where project_id='90000000-0000-0000-0000-000000000022' and recipient='company')<>117 then raise exception 'Future company percentage not applied'; end if;
 if (select amount from public.remuneration_allocations where project_id='90000000-0000-0000-0000-000000000022' and facilitator_id='90000000-0000-0000-0000-000000000011')<>round(78*(select investment_balance from public.facilitator_investment_totals() where facilitator_id='90000000-0000-0000-0000-000000000011')/(select sum(investment_balance) from public.facilitator_investment_totals()),2) then raise exception 'Future current investment weights wrong'; end if;
 state:=public.remuneration_distribution_status();
 if (state->>'balance')::numeric<>310.75 or (state->'company'->>'balance')::numeric<>145 then raise exception 'Unpaid totals incorrect: %',state; end if;
 if public.available_cash()<>6560 then raise exception 'Completion returned remuneration twice'; end if;
 -- Payments must be possible even with zero cash and must never change cash.
 before_cash:=public.available_cash();
 insert into public.project_expenses(project_id,expense_type,amount,expense_date)
 values('90000000-0000-0000-0000-000000000025','miscellaneous',before_cash,current_date) returning id into expense_id;
 if (public.remuneration_distribution_status()->'company'->>'payable')::numeric<>145 then raise exception 'Payable remuneration was limited by cash'; end if;
 perform public.pay_remuneration('90000000-0000-0000-0000-000000000033','company',null,10,current_date,'Exact cash');
 perform public.withdraw_remuneration('90000000-0000-0000-0000-000000000034','company',null,1,current_date,'Zero cash payment from legacy client');
 if public.available_cash()<>0 or (select count(*) from public.remuneration_withdrawals)<>4 then raise exception 'Payments changed cash or history'; end if;
 if (public.remuneration_distribution_status()->>'balance')::numeric<>299.75 or (public.remuneration_distribution_status()->>'paid')::numeric<>90.25 then raise exception 'Payments did not reduce remuneration by the exact amount'; end if;
 delete from public.project_expenses where id=expense_id;
 perform public.save_remuneration_split(0,100);
 preview:=public.calculate_project_settlement('90000000-0000-0000-0000-000000000023');
 perform public.change_project_status('90000000-0000-0000-0000-000000000023','submitted',preview);
 perform public.change_project_status('90000000-0000-0000-0000-000000000023','completed',preview);
 if (select sum(amount) from public.remuneration_allocations where project_id='90000000-0000-0000-0000-000000000023')<>0.03 then raise exception 'Cent rounding lost remuneration'; end if;
 if (select amount from public.remuneration_allocations where project_id='90000000-0000-0000-0000-000000000023' and facilitator_id='90000000-0000-0000-0000-000000000012')<>0.02 then raise exception 'Largest remainder rounding incorrect'; end if;
 update public.investors set facilitator_id=null where id in(inv1,inv2);
 preview:=public.calculate_project_settlement('90000000-0000-0000-0000-000000000024');
 perform public.change_project_status('90000000-0000-0000-0000-000000000024','submitted',preview);
 perform public.change_project_status('90000000-0000-0000-0000-000000000024','completed',preview);
 if (public.remuneration_distribution_status()->>'unallocated')::numeric<>0.03 then raise exception 'Unfunded facilitator pool should remain unallocated'; end if;
 if has_table_privilege('authenticated','public.remuneration_withdrawals','INSERT') or has_table_privilege('authenticated','public.remuneration_allocations','UPDATE') then raise exception 'Financial ledger is client writable'; end if;
 if has_function_privilege('anon','public.pay_remuneration(uuid,text,uuid,numeric,date,text)','EXECUTE') then raise exception 'Anonymous payout access'; end if;
end $$;
rollback;
