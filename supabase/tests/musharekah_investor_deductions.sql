-- Disposable database only. Profit splits, postings and remuneration roll back.
begin;
insert into auth.users(id) values ('92000000-0000-0000-0000-000000000001');
select set_config('request.jwt.claim.sub','92000000-0000-0000-0000-000000000001',true);
insert into public.investors(id,first_name,last_name,inheritor_name) values
 ('92000000-0000-0000-0000-000000000011','Investor','Example','Heir');
insert into public.partners(id,first_name,last_name,phone_number,inheritor_name,inheritor_phone_number) values
 ('92000000-0000-0000-0000-000000000012','Partner','Example','0700000001','Heir','0700000002');
insert into public.projects(id,name,code_number,total_price,project_base,start_date) values
 ('92000000-0000-0000-0000-000000000021','Forty thousand profit','MUSH-INVESTOR-DEDUCTIONS',80000,'Musharekah',current_date),
 ('92000000-0000-0000-0000-000000000022','Partner only','MUSH-PARTNER-ONLY',50000,'Musharekah',current_date),
 ('92000000-0000-0000-0000-000000000023','Cent rounding','MUSH-CENTS',3.05,'Musharekah',current_date);
insert into public.project_partners(project_id,partner_id) select id,'92000000-0000-0000-0000-000000000012' from public.projects where code_number like 'MUSH-%';
insert into public.project_expense_types(project_id,expense_type) select id,'miscellaneous' from public.projects where code_number like 'MUSH-%';
set local role authenticated;
insert into public.investments(investor_id,amount,investment_date) values ('92000000-0000-0000-0000-000000000011',100000,current_date);
insert into public.project_expenses(project_id,expense_type,expense_date,amount,funding_partner_id) values
 ('92000000-0000-0000-0000-000000000021','miscellaneous',current_date,20000,null),
 ('92000000-0000-0000-0000-000000000021','miscellaneous',current_date,20000,'92000000-0000-0000-0000-000000000012'),
 ('92000000-0000-0000-0000-000000000022','miscellaneous',current_date,10000,'92000000-0000-0000-0000-000000000012'),
 ('92000000-0000-0000-0000-000000000023','miscellaneous',current_date,1,null),
 ('92000000-0000-0000-0000-000000000023','miscellaneous',current_date,2,'92000000-0000-0000-0000-000000000012');
do $$ declare pid uuid:='92000000-0000-0000-0000-000000000021'; preview jsonb; saved jsonb; before_cash numeric; begin
 preview:=public.calculate_project_settlement(pid);
 if (preview->>'net_result')::numeric<>40000 or (preview->>'investor_pool')::numeric<>15600 then raise exception 'Expected 20000 investor profit less 500 charity and 3900 remuneration: %',preview; end if;
 if 40000-public.musharekah_investor_result(pid,40000)<>20000 then raise exception 'Partner share must be the full 20000'; end if;
 if not (preview->>'musharekah_investor_deductions')::boolean then raise exception 'Missing calculation version'; end if;
 insert into public.project_financial_settings(project_id,charity_percentage,investor_percentage) values(pid,100,100);
 if (public.calculate_project_settlement(pid)->>'investor_pool')::numeric<>0 then raise exception 'Full charity should leave zero investor profit'; end if;
 update public.project_financial_settings set charity_percentage=0,investor_percentage=100 where project_id=pid;
 if (public.calculate_project_settlement(pid)->>'investor_pool')::numeric<>0 then raise exception 'Full remuneration should leave zero investor profit'; end if;
 update public.project_financial_settings set charity_percentage=2.5,investor_percentage=20 where project_id=pid;
 preview:=public.calculate_project_settlement(pid);
 before_cash:=public.available_cash();
 saved:=public.change_project_status(pid,'submitted',preview);
 saved:=public.change_project_status(pid,'completed',saved);
 if public.available_cash()<>before_cash+35600 then raise exception 'Cash must include only investor principal and net investor profit'; end if;
 if (select sum(amount) from public.investments where settlement_project_id=pid)<>15600 then raise exception 'Investor postings incorrect'; end if;
 if (select investor_remuneration from public.project_remuneration where project_id=pid)<>3900 then raise exception 'Remuneration charged partners profit'; end if;
 if (saved->>'remuneration_separate')::numeric<>3900 then raise exception 'Completion remuneration inconsistent'; end if;
 perform public.change_project_status(pid,'completed',preview);
 if public.calculate_project_settlement(pid)<>saved then raise exception 'Completed snapshot changed'; end if;
 if (select count(*) from public.investments where settlement_project_id=pid)<>1 then raise exception 'Retry duplicated investor profit'; end if;
 pid:='92000000-0000-0000-0000-000000000022';
 preview:=public.calculate_project_settlement(pid);
 if (preview->>'investor_pool')::numeric<>0 then raise exception 'Partner-only profit created investor profit'; end if;
 saved:=public.change_project_status(pid,'submitted',preview);
 saved:=public.change_project_status(pid,'completed',saved);
 if (select investor_remuneration from public.project_remuneration where project_id=pid)<>0 then raise exception 'Partner-only project charged remuneration'; end if;
 pid:='92000000-0000-0000-0000-000000000023';
 insert into public.project_financial_settings(project_id,charity_percentage,investor_percentage) values(pid,25,50);
 if public.musharekah_investor_result(pid,0.05)<>0.02 or (public.calculate_project_settlement(pid)->>'investor_pool')::numeric<>0 then raise exception 'Cent rounding incorrect'; end if;
 if public.musharekah_investor_result(pid,-0.05)<>-0.02 then raise exception 'Loss funding changed'; end if;
end $$;
rollback;
