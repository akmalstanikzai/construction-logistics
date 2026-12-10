-- Run against a disposable database with all migrations applied. No live fixtures.
begin;
insert into auth.users(id) values ('d0000000-0000-0000-0000-000000000001');
select set_config('request.jwt.claim.sub','d0000000-0000-0000-0000-000000000001',true);
insert into public.investors(id, first_name, last_name, inheritor_name)
values ('d0000000-0000-0000-0000-000000000011','Lock','Investor','Heir');
insert into public.investments(investor_id, amount, investment_date)
values ('d0000000-0000-0000-0000-000000000011',1000,current_date);
insert into public.projects(id,name,code_number,total_price,project_base,start_date)
values ('d0000000-0000-0000-0000-000000000021','Expense locking','EXPENSE-LOCK',700,'Murabeha',current_date);
insert into public.project_expense_types(project_id,expense_type)
values ('d0000000-0000-0000-0000-000000000021','miscellaneous');
insert into public.project_expenses(id,project_id,expense_type,amount,expense_date)
values ('d0000000-0000-0000-0000-000000000031','d0000000-0000-0000-0000-000000000021','miscellaneous',100,current_date);
insert into public.project_financial_settings(project_id,tax_percentage)
values ('d0000000-0000-0000-0000-000000000021',5);
insert into public.project_documents(id,project_id,expense_id,file_name,content_type,r2_key)
values ('d0000000-0000-0000-0000-000000000041','d0000000-0000-0000-0000-000000000021','d0000000-0000-0000-0000-000000000031','Expense.pdf','application/pdf','test/expense');
set local role authenticated;
do $$ declare preview jsonb; frozen_token text; command text; mutations integer := 0; begin
 -- Editable before submission, including expense deletion and re-creation.
 update public.project_expenses set amount=110 where id='d0000000-0000-0000-0000-000000000031';
 insert into public.project_expenses(project_id,expense_type,amount,expense_date,note)
 values ('d0000000-0000-0000-0000-000000000021','miscellaneous',1,current_date,'Temporary');
 delete from public.project_expenses where note='Temporary';
 update public.project_expense_types set enabled=false where project_id='d0000000-0000-0000-0000-000000000021';
 update public.project_expense_types set enabled=true where project_id='d0000000-0000-0000-0000-000000000021';
 update public.project_financial_settings set tax_percentage=6 where project_id='d0000000-0000-0000-0000-000000000021';
 update public.project_documents set file_name='Before submit.pdf' where id='d0000000-0000-0000-0000-000000000041';
 preview:=public.calculate_project_settlement('d0000000-0000-0000-0000-000000000021');
 perform public.change_project_status('d0000000-0000-0000-0000-000000000021','submitted',preview);
 frozen_token:=public.calculate_project_settlement('d0000000-0000-0000-0000-000000000021')->>'preview_token';
 for command in select unnest(array[
  $q$insert into public.project_expenses(project_id,expense_type,amount,expense_date) values ('d0000000-0000-0000-0000-000000000021','miscellaneous',1,current_date)$q$,
  $q$update public.project_expenses set amount=120 where id='d0000000-0000-0000-0000-000000000031'$q$,
  $q$delete from public.project_expenses where id='d0000000-0000-0000-0000-000000000031'$q$,
  $q$insert into public.project_expense_types(project_id,expense_type) values ('d0000000-0000-0000-0000-000000000021','security')$q$,
  $q$update public.project_expense_types set enabled=false where project_id='d0000000-0000-0000-0000-000000000021'$q$,
  $q$delete from public.project_expense_types where project_id='d0000000-0000-0000-0000-000000000021'$q$,
  $q$insert into public.project_financial_settings(project_id) values ('d0000000-0000-0000-0000-000000000021') on conflict(project_id) do update set tax_percentage=10$q$,
  $q$update public.project_financial_settings set tax_percentage=10 where project_id='d0000000-0000-0000-0000-000000000021'$q$,
  $q$delete from public.project_financial_settings where project_id='d0000000-0000-0000-0000-000000000021'$q$
 ]) loop
  begin
   execute command;
   raise exception 'Expected submitted expense lock: %', command;
  exception when raise_exception then
   if SQLERRM <> 'Project expenses and financial settings are read-only after submission.' then raise; end if;
   mutations:=mutations+1;
  end;
 end loop;
 for command in select unnest(array[
  $q$insert into public.project_documents(project_id,expense_id,file_name,content_type,r2_key) values ('d0000000-0000-0000-0000-000000000021','d0000000-0000-0000-0000-000000000031','New.pdf','application/pdf','test/new')$q$,
  $q$update public.project_documents set file_name='After submit.pdf' where id='d0000000-0000-0000-0000-000000000041'$q$,
  $q$delete from public.project_documents where id='d0000000-0000-0000-0000-000000000041'$q$
 ]) loop
  begin
   execute command;
   raise exception 'Expected submitted attachment lock: %', command;
  exception when raise_exception then
   if SQLERRM <> 'Expense attachments are read-only after submission.' then raise; end if;
   mutations:=mutations+1;
  end;
 end loop;
 if mutations<>12 then raise exception 'Did not exercise all mutation guards'; end if;
 if not exists(select 1 from public.project_expenses where id='d0000000-0000-0000-0000-000000000031' and amount=110) then raise exception 'Expenses no longer readable or amount changed'; end if;
 if not exists(select 1 from public.project_documents where id='d0000000-0000-0000-0000-000000000041') then raise exception 'Attachment no longer readable'; end if;
 if frozen_token is distinct from (public.calculate_project_settlement('d0000000-0000-0000-0000-000000000021')->>'preview_token') then raise exception 'Calculation changed after failed writes'; end if;
 begin
  delete from public.projects where id='d0000000-0000-0000-0000-000000000021';
  raise exception 'Expected parent deletion lock';
 exception when raise_exception then
  if SQLERRM <> 'Submitted projects cannot be deleted because their expenses are locked.' then raise; end if;
 end;
 -- Receipts and completion still work while expenses stay locked.
 perform public.record_project_installment('d0000000-0000-0000-0000-000000000051','d0000000-0000-0000-0000-000000000021',50,current_date,'Allowed receipt');
 preview:=public.calculate_project_settlement('d0000000-0000-0000-0000-000000000021');
 perform public.change_project_status('d0000000-0000-0000-0000-000000000021','completed',preview);
 begin
  update public.project_expenses set amount=130 where id='d0000000-0000-0000-0000-000000000031';
  raise exception 'Expected completed expense lock';
 exception when raise_exception then
  if SQLERRM not like 'Completed project finances are locked%' then raise; end if;
 end;
end $$;
rollback;
