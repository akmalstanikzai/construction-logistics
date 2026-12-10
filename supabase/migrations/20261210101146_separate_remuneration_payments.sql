-- Remove unpaid remuneration from cash once. Previous payments already reduced
-- cash, so subtracting gross earnings would charge those payments twice. Do not
-- clamp a deficit: that would create cash if old remuneration has been spent.
lock table public.investments in share row exclusive mode;
select 1 from private.company_cash where id for update;
select 1 from public.remuneration_split_settings where id for update;
update private.company_cash set balance = balance
 - (select coalesce(sum(investor_remuneration+company_remuneration),0) from public.project_remuneration)
 + (select coalesce(sum(amount),0) from public.remuneration_withdrawals)
where id;

-- Freeze the facilitator funding weights when earnings enter remuneration.
-- Existing allocated projects retain their recorded weights. Older unallocated
-- earnings have no saved funding history: freeze current weights once here.
alter table public.project_remuneration add column facilitator_snapshot jsonb not null default '[]'::jsonb;
update public.project_remuneration r set facilitator_snapshot = coalesce(
 (select jsonb_agg(jsonb_build_object('facilitator_id',a.facilitator_id,'investment_brought',a.investment_brought) order by a.facilitator_id)
  from public.remuneration_allocations a where a.project_id=r.project_id and a.recipient='facilitator' and a.investment_brought>0),
 (select jsonb_agg(to_jsonb(f) order by facilitator_id) from public.facilitator_investment_totals() f where investment_brought>0),
 '[]'::jsonb);

create or replace function public.project_completion_cash(p_project_id uuid) returns numeric
language plpgsql security definer set search_path='' as $$
declare settlement jsonb; answer numeric;
begin
 if auth.uid() is null then raise exception 'Sign in to view completion cash.'; end if;
 settlement:=public.calculate_project_settlement(p_project_id);
 if settlement ? 'cash_return' then return (settlement->>'cash_return')::numeric; end if;
 select coalesce(sum(amount),0) into answer from public.project_expenses where project_id=p_project_id and expense_type<>'tax' and funding_partner_id is null;
 answer:=answer+(select coalesce(sum((e->>'allocation')::numeric),0) from jsonb_array_elements(settlement->'rows') e where e->>'id'<>'unallocated')
  -(select coalesce(sum(amount),0) from public.project_installments where project_id=p_project_id);
 return answer;
end;
$$;


create or replace function private.return_completed_project_cash() returns trigger
language plpgsql security definer set search_path='' as $$
declare returned numeric; received numeric; adjustment numeric; earned numeric;
begin
 if old.investor_settlement is not null or new.investor_settlement is null then return new; end if;
 if auth.uid() is null then raise exception 'Sign in to complete a project.'; end if;
 select investor_remuneration+company_remuneration into earned from private.project_remuneration_amounts(new.id,(new.investor_settlement->>'net_result')::numeric);
 select coalesce(sum(amount),0) into returned from public.project_expenses where project_id=new.id and expense_type<>'tax' and funding_partner_id is null;
 returned:=returned+(select coalesce(sum((e->>'allocation')::numeric),0) from jsonb_array_elements(new.investor_settlement->'rows') e where e->>'id'<>'unallocated');
 select coalesce(sum(amount),0) into received from public.project_installments where project_id=new.id;
 adjustment:=returned-received;
 update private.company_cash set balance=balance+adjustment where id and (adjustment>=0 or balance+adjustment>=0);
 if not found then raise exception 'Insufficient cash to settle project allocations. Add funds before completing.'; end if;
 new.investor_settlement:=new.investor_settlement||jsonb_build_object('cash_return',adjustment,'total_cash_return',returned,'installments_received',received,'remuneration_in_cash',0,'remuneration_separate',earned);
 return new;
end;
$$;


create or replace function private.record_completed_remuneration() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
 if old.investor_settlement is null and new.investor_settlement is not null then
  if auth.uid() is null then raise exception 'Sign in to complete a project.'; end if;
  -- Serialize recipient capture with facilitator deletion without granting
  -- callers write access to the remuneration settings row.
  perform pg_catalog.pg_advisory_xact_lock(20261210,1);
  insert into public.project_remuneration(project_id,investor_remuneration,company_remuneration,completed_at,facilitator_snapshot)
   select new.id,a.investor_remuneration,a.company_remuneration,(new.investor_settlement->>'posted_at')::timestamptz,
    coalesce((select jsonb_agg(to_jsonb(f) order by facilitator_id) from public.facilitator_investment_totals() f where investment_brought>0),'[]'::jsonb)
   from private.project_remuneration_amounts(new.id,(new.investor_settlement->>'net_result')::numeric) a;
 end if;
 return new;
end;
$$;

create or replace function private.allocate_project_remuneration(p_project_id uuid) returns void
language plpgsql security definer set search_path='' as $$
declare settings public.remuneration_split_settings; earned numeric; company numeric; pool numeric; introduced numeric; snapshot jsonb;
begin
 select * into settings from public.remuneration_split_settings where id for update;
 select investor_remuneration+company_remuneration,facilitator_snapshot into earned,snapshot from public.project_remuneration where project_id=p_project_id;
 if not found then raise exception 'Project remuneration not found.'; end if;
 if exists(select 1 from public.remuneration_allocations where project_id=p_project_id) then return; end if;
 if settings.company_percentage is null then
  insert into public.remuneration_allocations(project_id,recipient,amount) values(p_project_id,'unallocated',earned);
  return;
 end if;
 company:=round(earned*settings.company_percentage/100,2); pool:=earned-company;
 insert into public.remuneration_allocations(project_id,recipient,amount,company_percentage,facilitator_percentage)
  values(p_project_id,'company',company,settings.company_percentage,settings.facilitator_percentage);
 select coalesce(sum(investment_brought),0) into introduced from jsonb_to_recordset(snapshot) as f(facilitator_id uuid, investment_brought numeric);
 if introduced=0 then
  insert into public.remuneration_allocations(project_id,recipient,amount,company_percentage,facilitator_percentage)
   values(p_project_id,'unallocated',pool,settings.company_percentage,settings.facilitator_percentage);
 else
  -- Largest remainder rounding preserves every cent in the facilitator pool.
  insert into public.remuneration_allocations(project_id,recipient,facilitator_id,amount,company_percentage,facilitator_percentage,investment_brought)
   with exact as (
    select facilitator_id,investment_brought,pool*100*investment_brought/introduced as cents
    from jsonb_to_recordset(snapshot) as f(facilitator_id uuid, investment_brought numeric) where investment_brought>0
   ), ranked as (
    select *,row_number() over(order by cents-floor(cents) desc,facilitator_id) as ranking,
     pool*100-sum(floor(cents)) over() as remaining from exact
   ) select p_project_id,'facilitator',facilitator_id,(floor(cents)+case when ranking<=remaining then 1 else 0 end)/100,
    settings.company_percentage,settings.facilitator_percentage,investment_brought from ranked;
 end if;
end;
$$;

create or replace function public.save_remuneration_split(p_company numeric,p_facilitators numeric) returns void
language plpgsql security definer set search_path='' as $$
declare initial boolean; item record;
begin
 if auth.uid() is null then raise exception 'Sign in to save remuneration percentages.'; end if;
 if p_company is null or p_facilitators is null or p_company not between 0 and 100 or p_facilitators not between 0 and 100
  or p_company<>round(p_company,2) or p_facilitators<>round(p_facilitators,2) or p_company+p_facilitators<>100 then
  raise exception 'Company and facilitator percentages must total 100, with at most two decimal places.';
 end if;
 -- This row serializes allocations, settings and payments independently of cash.
 select company_percentage is null into initial from public.remuneration_split_settings where id for update;
 update public.remuneration_split_settings set company_percentage=p_company,facilitator_percentage=p_facilitators,updated_at=statement_timestamp() where id;
 if initial then
  delete from public.remuneration_allocations where recipient='unallocated';
  for item in select project_id from public.project_remuneration loop
   perform private.allocate_project_remuneration(item.project_id);
  end loop;
 end if;
end;
$$;

create function public.pay_remuneration(p_id uuid,p_recipient text,p_facilitator_id uuid,p_amount numeric,p_date date,p_note text default '')
returns public.remuneration_withdrawals language plpgsql security definer set search_path='' as $$
declare previous public.remuneration_withdrawals; earned numeric; paid numeric; result public.remuneration_withdrawals;
begin
 if auth.uid() is null then raise exception 'Sign in to pay remuneration.'; end if;
 if p_id is null or p_recipient is null or p_recipient not in ('company','facilitator') or
  (p_recipient='company' and p_facilitator_id is not null) or (p_recipient='facilitator' and p_facilitator_id is null) then raise exception 'Choose the company or a facilitator.'; end if;
 if p_amount is null or p_amount<=0 or p_amount::text in ('NaN','Infinity','-Infinity') or p_amount<>round(p_amount,2) or p_date is null or p_date>(statement_timestamp() at time zone 'Asia/Kabul')::date then
  raise exception 'Enter a positive amount with at most two decimal places and a valid payment date.';
 end if;
 perform 1 from public.remuneration_split_settings where id for update;
 select * into previous from public.remuneration_withdrawals where id=p_id;
 if found then
  if previous.recipient<>p_recipient or previous.facilitator_id is distinct from p_facilitator_id or previous.amount<>p_amount or previous.withdrawal_date<>p_date or previous.note<>coalesce(trim(p_note),'') then
   raise exception 'This payment ID already belongs to another payment.';
  end if;
  return previous;
 end if;
 select coalesce(sum(amount),0) into earned from public.remuneration_allocations where recipient=p_recipient and facilitator_id is not distinct from p_facilitator_id;
 select coalesce(sum(amount),0) into paid from public.remuneration_withdrawals where recipient=p_recipient and facilitator_id is not distinct from p_facilitator_id;
 if p_amount>earned-paid then raise exception 'Payment exceeds this recipient''s unpaid remuneration balance.'; end if;
 insert into public.remuneration_withdrawals(id,recipient,facilitator_id,amount,withdrawal_date,note)
  values(p_id,p_recipient,p_facilitator_id,p_amount,p_date,coalesce(trim(p_note),'')) returning * into result;
 return result;
end;
$$;

revoke all on function public.pay_remuneration(uuid,text,uuid,numeric,date,text) from public,anon;
grant execute on function public.pay_remuneration(uuid,text,uuid,numeric,date,text) to authenticated;

-- Keep old clients safe: the former endpoint now has payment-only semantics.
-- The historical table and dates stay intact; no payment is rewritten or replayed.
create or replace function public.withdraw_remuneration(p_id uuid,p_recipient text,p_facilitator_id uuid,p_amount numeric,p_date date,p_note text default '')
returns public.remuneration_withdrawals language sql security invoker set search_path='' as $$
 select public.pay_remuneration(p_id,p_recipient,p_facilitator_id,p_amount,p_date,p_note);
$$;

create or replace function public.remuneration_distribution_status() returns jsonb
language plpgsql security definer set search_path='' as $$
declare company jsonb; people jsonb; settings public.remuneration_split_settings; unallocated numeric;
begin
 if auth.uid() is null then raise exception 'Sign in to view remuneration distribution.'; end if;
 select * into settings from public.remuneration_split_settings where id;
 select coalesce(sum(amount),0) into unallocated from public.remuneration_allocations where recipient='unallocated';
 with amounts as (
  select coalesce((select sum(amount) from public.remuneration_allocations where recipient='company'),0) earned,
   coalesce((select sum(amount) from public.remuneration_withdrawals where recipient='company'),0) paid
 ) select jsonb_build_object('earned',earned,'paid',paid,'withdrawn',paid,'balance',earned-paid,'payable',greatest(earned-paid,0)) into company from amounts;
 with amounts as (
  select f.id,f.first_name,f.last_name,
   coalesce((select sum(amount) from public.remuneration_allocations a where a.facilitator_id=f.id),0) earned,
   coalesce((select sum(amount) from public.remuneration_withdrawals w where w.facilitator_id=f.id),0) paid
  from public.facilitators f
 ) select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',concat_ws(' ',first_name,last_name),'earned',earned,'paid',paid,'withdrawn',paid,
  'balance',earned-paid,'payable',greatest(earned-paid,0)) order by last_name,first_name,id),'[]'::jsonb) into people from amounts;
 return jsonb_build_object('company_percentage',settings.company_percentage,'facilitator_percentage',settings.facilitator_percentage,
  'company',company,'facilitators',people,'unallocated',unallocated,
  'earned',(select coalesce(sum(amount),0) from public.remuneration_allocations),
  'paid',(select coalesce(sum(amount),0) from public.remuneration_withdrawals),
  'withdrawn',(select coalesce(sum(amount),0) from public.remuneration_withdrawals),
  'balance',(select coalesce(sum(amount),0) from public.remuneration_allocations)-(select coalesce(sum(amount),0) from public.remuneration_withdrawals));
end;
$$;
revoke all on function public.remuneration_distribution_status() from public,anon;
grant execute on function public.remuneration_distribution_status() to authenticated;

-- Replacing existing routines preserves grants; restate private function access.
revoke all on function private.record_completed_remuneration() from public,anon,authenticated;
revoke all on function private.allocate_project_remuneration(uuid) from public,anon,authenticated;
revoke all on function private.return_completed_project_cash() from public,anon,authenticated;
revoke all on function public.project_completion_cash(uuid) from public,anon;
grant execute on function public.project_completion_cash(uuid) to authenticated;

-- Keep a snapshotted recipient available even before the initial split is saved.
-- Later investor relinking cannot erase the person owed a historical share.
create function private.guard_remuneration_snapshot_facilitator() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 perform pg_catalog.pg_advisory_xact_lock(20261210,1);
 if exists (
  select 1 from public.project_remuneration r
  cross join lateral jsonb_array_elements(r.facilitator_snapshot) f
  where r.investor_remuneration+r.company_remuneration>0 and f->>'facilitator_id'=old.id::text
 ) then raise exception 'Facilitators with saved remuneration shares cannot be deleted.'; end if;
 return old;
end;
$$;
revoke all on function private.guard_remuneration_snapshot_facilitator() from public,anon,authenticated;
create trigger aa_guard_remuneration_snapshot_facilitator before delete on public.facilitators
 for each row execute function private.guard_remuneration_snapshot_facilitator();
