-- Disposable database only; verifies withdrawals affect new remuneration weights.
begin;
insert into auth.users(id) values ('91000000-0000-0000-0000-000000000001');
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000001',true);
insert into public.facilitators(id,first_name,last_name,phone_number,inheritor_name,inheritor_phone_number) values
 ('91000000-0000-0000-0000-000000000011','Current','One','0700000001','Heir','0700000002'),
 ('91000000-0000-0000-0000-000000000012','Current','Two','0700000003','Heir','0700000004');
insert into public.projects(id,name,code_number,total_price,project_base,start_date) values
 ('91000000-0000-0000-0000-000000000021','Initial balance','CURRENT-1',1000,'Murabeha',current_date),
 ('91000000-0000-0000-0000-000000000022','After withdrawal','CURRENT-2',1000,'Murabeha',current_date),
 ('91000000-0000-0000-0000-000000000023','Fully withdrawn','CURRENT-3',1000,'Murabeha',current_date);
set local role authenticated;
do $$ declare inv1 uuid; inv2 uuid; preview jsonb; remaining numeric; weight numeric; expected numeric; before_cash numeric; begin
 select investor_id into inv1 from public.create_investor_with_registered_facilitator('Investor','One',array['0700000011'],'Heir',array['0700000012'],1000,current_date,'','91000000-0000-0000-0000-000000000011');
 select investor_id into inv2 from public.create_investor_with_registered_facilitator('Investor','Two',array['0700000013'],'Heir',array['0700000014'],1000,current_date,'','91000000-0000-0000-0000-000000000012');
 preview:=public.calculate_project_settlement('91000000-0000-0000-0000-000000000021');
 perform public.change_project_status('91000000-0000-0000-0000-000000000021','submitted',preview);
 perform public.change_project_status('91000000-0000-0000-0000-000000000021','completed',preview);
 perform public.withdraw_investment(inv1,500,current_date,'Current balance test');
 select investment_balance into weight from public.facilitator_investment_totals() where facilitator_id='91000000-0000-0000-0000-000000000011';
 expected:=round(117*weight/(select sum(investment_balance) from public.facilitator_investment_totals()),2);
 before_cash:=public.available_cash();
 perform public.save_remuneration_split(40,60);
 if (select amount from public.remuneration_allocations where project_id='91000000-0000-0000-0000-000000000021' and facilitator_id='91000000-0000-0000-0000-000000000011')<>expected then raise exception 'Initial split ignored withdrawal after completion'; end if;
 perform public.pay_remuneration('91000000-0000-0000-0000-000000000031','facilitator','91000000-0000-0000-0000-000000000011',expected,current_date,'Saved share');
 if public.available_cash()<>before_cash then raise exception 'Split or payment changed cash'; end if;
 perform public.withdraw_investment(inv1,100,current_date,'Current balance test');
 preview:=public.calculate_project_settlement('91000000-0000-0000-0000-000000000022');
 perform public.change_project_status('91000000-0000-0000-0000-000000000022','submitted',preview);
 perform public.change_project_status('91000000-0000-0000-0000-000000000022','completed',preview);
 if (select (f->>'investment_brought')::numeric from public.project_remuneration r cross join lateral jsonb_array_elements(r.facilitator_snapshot) f where r.project_id='91000000-0000-0000-0000-000000000022' and f->>'facilitator_id'='91000000-0000-0000-0000-000000000011') is distinct from (select investment_balance from public.facilitator_investment_totals() where facilitator_id='91000000-0000-0000-0000-000000000011') then raise exception 'Completion did not snapshot current balance'; end if;
 select investment_balance into remaining from public.facilitator_investment_totals() where facilitator_id='91000000-0000-0000-0000-000000000011';
 perform public.withdraw_investment(inv1,remaining,current_date,'Current balance test');
 -- A zero-return project cannot credit new profit to the fully withdrawn investor.
 update public.projects set total_price=0 where id='91000000-0000-0000-0000-000000000023';
 preview:=public.calculate_project_settlement('91000000-0000-0000-0000-000000000023');
 perform public.change_project_status('91000000-0000-0000-0000-000000000023','submitted',preview);
 perform public.change_project_status('91000000-0000-0000-0000-000000000023','completed',preview);
 if exists(select 1 from public.remuneration_allocations where project_id='91000000-0000-0000-0000-000000000023' and facilitator_id='91000000-0000-0000-0000-000000000011') then raise exception 'Fully withdrawn investor retained a weight'; end if;
 if (select amount from public.remuneration_allocations where project_id='91000000-0000-0000-0000-000000000021' and facilitator_id='91000000-0000-0000-0000-000000000011')<>expected then raise exception 'Withdrawal rewrote a paid historical share'; end if;
 if (select sum(amount) from public.remuneration_withdrawals)<>expected then raise exception 'Payment history changed'; end if;
end $$;
rollback;
