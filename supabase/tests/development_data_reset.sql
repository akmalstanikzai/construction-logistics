-- Disposable database only. Even the reset is rolled back at the end.
begin;
insert into auth.users(id) values ('93000000-0000-0000-0000-000000000001');
select set_config('request.jwt.claim.sub','93000000-0000-0000-0000-000000000001',true);
insert into private.investor_staff(user_id) values ('93000000-0000-0000-0000-000000000001');
insert into public.facilitators(id,first_name,last_name,phone_number,inheritor_name,inheritor_phone_number)
 values('93000000-0000-0000-0000-000000000011','Reset','Facilitator','0700000001','Heir','0700000002');
insert into public.partners(id,first_name,last_name,phone_number,inheritor_name,inheritor_phone_number)
 values('93000000-0000-0000-0000-000000000012','Reset','Partner','0700000001','Heir','0700000002');
insert into public.muzaribs(id,first_name,last_name,phone_number,inheritor_name,inheritor_phone_number)
 values('93000000-0000-0000-0000-000000000013','Reset','Muzarib','0700000001','Heir','0700000002');
insert into public.projects(id,name,code_number,total_price,project_base,start_date)
 values('93000000-0000-0000-0000-000000000021','Reset completed','RESET-COMPLETE',150,'Musharekah',current_date),
 ('93000000-0000-0000-0000-000000000022','Reset submitted','RESET-SUBMIT',100,'Murabeha',current_date);
insert into public.project_partners(project_id,partner_id) values('93000000-0000-0000-0000-000000000021','93000000-0000-0000-0000-000000000012');
insert into public.project_expense_types(project_id,expense_type) values('93000000-0000-0000-0000-000000000021','miscellaneous');
insert into public.project_documents(project_id,file_name,content_type,r2_key) values('93000000-0000-0000-0000-000000000021','test.pdf','application/pdf','reset/test.pdf');
set local role authenticated;
do $$ declare investor uuid; preview jsonb; begin
 select investor_id into investor from public.create_investor_with_registered_facilitator('Reset','Investor',array['0700000011'],'Heir',array['0700000012'],10000,current_date,'','93000000-0000-0000-0000-000000000011');
 insert into public.project_expenses(project_id,expense_type,amount,expense_date) values('93000000-0000-0000-0000-000000000021','miscellaneous',100,current_date);
 insert into public.project_financial_settings(project_id,charity_percentage,investor_percentage) values('93000000-0000-0000-0000-000000000021',2.5,20);
 perform public.save_remuneration_split(40,60);
 preview:=public.calculate_project_settlement('93000000-0000-0000-0000-000000000021');
 perform public.change_project_status('93000000-0000-0000-0000-000000000021','submitted',preview);
 perform public.record_project_installment('93000000-0000-0000-0000-000000000031','93000000-0000-0000-0000-000000000021',10,current_date,'Reset receipt');
 perform public.change_project_status('93000000-0000-0000-0000-000000000021','completed',preview);
 perform public.pay_remuneration('93000000-0000-0000-0000-000000000032','company',null,1,current_date,'Reset payment');
 preview:=public.calculate_project_settlement('93000000-0000-0000-0000-000000000022');
 perform public.change_project_status('93000000-0000-0000-0000-000000000022','submitted',preview);
 -- Missing confirmation and missing identity must leave data intact.
 begin
  perform public.reset_development_data('wrong');
  raise exception 'Expected confirmation rejection';
 exception when raise_exception then if SQLERRM<>'Confirm erasing all system data before continuing.' then raise; end if; end;
 perform set_config('request.jwt.claim.sub','',true);
 begin
  perform public.reset_development_data('ERASE ALL DATA');
  raise exception 'Expected sign-in rejection';
 exception when raise_exception then if SQLERRM<>'Sign in to reset development data.' then raise; end if; end;
 perform set_config('request.jwt.claim.sub','93000000-0000-0000-0000-000000000001',true);
 if (select count(*) from public.projects)<>2 then raise exception 'Rejected reset changed data'; end if;
 if has_function_privilege('anon','public.reset_development_data(text)','EXECUTE') then raise exception 'Anonymous reset access'; end if;
 if has_table_privilege('authenticated','public.projects','TRUNCATE') then raise exception 'Direct truncate granted'; end if;
end $$;
reset role;
update private.development_reset_control set enabled=false;
set local role authenticated;
do $$ begin
 begin
  perform public.reset_development_data('ERASE ALL DATA');
  raise exception 'Expected disabled reset rejection';
 exception when raise_exception then if SQLERRM<>'Development data reset is disabled.' then raise; end if; end;
 if (select count(*) from public.projects)<>2 then raise exception 'Disabled reset changed data'; end if;
 begin
  update private.development_reset_control set enabled=true;
  raise exception 'Caller enabled reset';
 exception when insufficient_privilege then null; end;
end $$;
reset role;
update private.development_reset_control set enabled=true;
-- A failure after truncation must roll back all deletion and balances.
alter table public.remuneration_split_settings add constraint reset_failure_fixture check(false) not valid;
set local role authenticated;
do $$ declare before_cash numeric:=public.available_cash(); begin
 begin
  perform public.reset_development_data('ERASE ALL DATA');
  raise exception 'Expected fixture failure';
 exception when check_violation then null; end;
 if (select count(*) from public.projects)<>2 or public.available_cash()<>before_cash
  or (public.remuneration_balance()->>'total')::numeric<>9.75
 then raise exception 'Failed reset partially erased data'; end if;
end $$;
reset role;
alter table public.remuneration_split_settings drop constraint reset_failure_fixture;
-- Fingerprint business routines, table definitions, triggers, policies and grants.
create temp table reset_schema_before as
 select 'routine' as kind,p.oid::text as id,pg_get_functiondef(p.oid)||coalesce(p.proacl::text,'') as definition
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private')
 union all select 'trigger',oid::text,pg_get_triggerdef(oid) from pg_trigger where not tgisinternal
 union all select 'relation',c.oid::text,c.relname||c.relrowsecurity::text||coalesce(c.relacl::text,'') from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','private')
 union all select 'column',attrelid::text||':'||attnum::text,attname||atttypid::text||attnotnull::text||coalesce(attacl::text,'') from pg_attribute where attnum>0 and not attisdropped
 union all select 'policy',oid::text,polname||coalesce(polqual::text,'')||coalesce(polwithcheck::text,'') from pg_policy;
set local role authenticated;
select public.reset_development_data('ERASE ALL DATA');
do $$ declare item record; total bigint; begin
 for item in select tablename from pg_tables where schemaname='public' and tablename<>'remuneration_split_settings' loop
  execute format('select count(*) from public.%I',item.tablename) into total;
  if total<>0 then raise exception 'Reset left rows in %',item.tablename; end if;
 end loop;
 if public.available_cash()<>0 or (public.remuneration_balance()->>'total')::numeric<>0
  or (public.remuneration_distribution_status()->>'balance')::numeric<>0 then raise exception 'Reset left stale balances'; end if;
 if (select count(*) from public.remuneration_split_settings)<>1 or (public.remuneration_distribution_status()->>'company_percentage') is not null then raise exception 'Split settings not reset'; end if;
end $$;
reset role;
do $$ begin
 if not exists(select 1 from auth.users where id='93000000-0000-0000-0000-000000000001')
  or not exists(select 1 from private.investor_staff where user_id='93000000-0000-0000-0000-000000000001') then raise exception 'Reset erased login or access records'; end if;
 if exists(select 1 from reset_schema_before b where
  case b.kind
   when 'routine' then b.definition is distinct from (select pg_get_functiondef(p.oid)||coalesce(p.proacl::text,'') from pg_proc p where p.oid=b.id::oid)
   when 'trigger' then b.definition is distinct from (select pg_get_triggerdef(t.oid) from pg_trigger t where t.oid=b.id::oid)
   when 'relation' then b.definition is distinct from (select c.relname||c.relrowsecurity::text||coalesce(c.relacl::text,'') from pg_class c where c.oid=b.id::oid)
   when 'column' then b.definition is distinct from (select attname||atttypid::text||attnotnull::text||coalesce(attacl::text,'') from pg_attribute where attrelid=split_part(b.id,':',1)::oid and attnum=split_part(b.id,':',2)::int)
   when 'policy' then b.definition is distinct from (select polname||coalesce(polqual::text,'')||coalesce(polwithcheck::text,'') from pg_policy where oid=b.id::oid)
  end) then raise exception 'Reset changed schema or logic'; end if;
end $$;
-- Prove ordinary data entry and completion still work after reset, and a
-- second reset clears the new records too.
set local role authenticated;
do $$ declare investor uuid; project uuid; preview jsonb; begin
 select investor_id into investor from public.create_investor_with_registered_facilitator('Fresh','Investor',array['0700000011'],'Heir',array['0700000012'],1000,current_date,'',null);
 insert into public.projects(name,code_number,total_price,project_base,start_date) values('Fresh','RESET-FRESH',100,'Murabeha',current_date) returning id into project;
 preview:=public.calculate_project_settlement(project);
 perform public.change_project_status(project,'submitted',preview);
 perform public.change_project_status(project,'completed',preview);
 if (public.remuneration_balance()->>'total')::numeric<>19.5 or public.available_cash()<>1078 then raise exception 'Fresh completion broken after reset'; end if;
 perform public.reset_development_data('ERASE ALL DATA');
 if public.available_cash()<>0 or exists(select 1 from public.projects) then raise exception 'Repeated reset failed'; end if;
end $$;
rollback;
