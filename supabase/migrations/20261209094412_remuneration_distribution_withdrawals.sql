-- Serialize migration cash recognition with completion and financial writes.
lock table public.investments in share row exclusive mode;
select 1 from private.company_cash where id for update;

-- Permanent cash-payment history; only the payout RPC can append entries.
create table public.remuneration_withdrawals (
 id uuid primary key,
 recipient text not null check (recipient in ('company','facilitator')),
 facilitator_id uuid references public.facilitators(id) on delete restrict,
 amount numeric(18,2) not null check (amount > 0 and amount::text not in ('NaN','Infinity','-Infinity')),
 withdrawal_date date not null,
 note text not null default '',
 created_by uuid not null default auth.uid() references auth.users(id) on delete restrict,
 created_at timestamptz not null default now(),
 constraint withdrawal_recipient_check check ((recipient='company' and facilitator_id is null) or (recipient='facilitator' and facilitator_id is not null))
);
create index remuneration_withdrawals_facilitator_idx on public.remuneration_withdrawals(facilitator_id);
alter table public.remuneration_withdrawals enable row level security;
revoke all on public.remuneration_withdrawals from public,anon,authenticated;
grant select on public.remuneration_withdrawals to authenticated;
create policy "Company users can read remuneration withdrawals" on public.remuneration_withdrawals for select to authenticated using (true);

create table public.remuneration_split_settings (
 id boolean primary key default true check(id),
 company_percentage numeric(5,2), facilitator_percentage numeric(5,2), updated_at timestamptz,
 check ((company_percentage is null and facilitator_percentage is null) or
  (company_percentage is not null and facilitator_percentage is not null and company_percentage between 0 and 100
   and facilitator_percentage between 0 and 100 and company_percentage+facilitator_percentage=100))
);
insert into public.remuneration_split_settings(id) values(true);
alter table public.remuneration_split_settings enable row level security;
revoke all on public.remuneration_split_settings from public,anon,authenticated;
grant select on public.remuneration_split_settings to authenticated;
create policy "Company users can read split settings" on public.remuneration_split_settings for select to authenticated using(true);

create table public.remuneration_allocations (
 id uuid primary key default gen_random_uuid(),
 project_id uuid not null references public.project_remuneration(project_id) on delete restrict,
 recipient text not null check(recipient in ('company','facilitator','unallocated')),
 facilitator_id uuid references public.facilitators(id) on delete restrict,
 amount numeric(18,2) not null check(amount>=0),
 company_percentage numeric(5,2), facilitator_percentage numeric(5,2),
 investment_brought numeric not null default 0,
 created_at timestamptz not null default now(),
 check ((recipient='facilitator' and facilitator_id is not null) or (recipient<>'facilitator' and facilitator_id is null))
);
create unique index remuneration_allocation_once on public.remuneration_allocations
 (project_id,recipient,coalesce(facilitator_id,'00000000-0000-0000-0000-000000000000'::uuid));
create index remuneration_allocation_facilitator_idx on public.remuneration_allocations(facilitator_id);
alter table public.remuneration_allocations enable row level security;
revoke all on public.remuneration_allocations from public,anon,authenticated;
grant select on public.remuneration_allocations to authenticated;
create policy "Company users can read allocations" on public.remuneration_allocations for select to authenticated using(true);

create function private.allocate_project_remuneration(p_project_id uuid) returns void
language plpgsql security definer set search_path='' as $$
declare settings public.remuneration_split_settings; earned numeric; company numeric; pool numeric; introduced numeric;
begin
 select * into settings from public.remuneration_split_settings where id for update;
 select investor_remuneration+company_remuneration into earned from public.project_remuneration where project_id=p_project_id;
 if not found then raise exception 'Project remuneration not found.'; end if;
 if exists(select 1 from public.remuneration_allocations where project_id=p_project_id) then return; end if;
 if settings.company_percentage is null then
  insert into public.remuneration_allocations(project_id,recipient,amount) values(p_project_id,'unallocated',earned);
  return;
 end if;
 company:=round(earned*settings.company_percentage/100,2); pool:=earned-company;
 insert into public.remuneration_allocations(project_id,recipient,amount,company_percentage,facilitator_percentage)
  values(p_project_id,'company',company,settings.company_percentage,settings.facilitator_percentage);
 select coalesce(sum(investment_brought),0) into introduced from public.facilitator_investment_totals();
 if introduced=0 then
  insert into public.remuneration_allocations(project_id,recipient,amount,company_percentage,facilitator_percentage)
   values(p_project_id,'unallocated',pool,settings.company_percentage,settings.facilitator_percentage);
 else
  -- Largest remainder rounding preserves every cent in the facilitator pool.
  insert into public.remuneration_allocations(project_id,recipient,facilitator_id,amount,company_percentage,facilitator_percentage,investment_brought)
   with exact as (
    select facilitator_id,investment_brought,pool*100*investment_brought/introduced as cents
    from public.facilitator_investment_totals() where investment_brought>0
   ), ranked as (
    select *,row_number() over(order by cents-floor(cents) desc,facilitator_id) as ranking,
     pool*100-sum(floor(cents)) over() as remaining from exact
   ) select p_project_id,'facilitator',facilitator_id,(floor(cents)+case when ranking<=remaining then 1 else 0 end)/100,
    settings.company_percentage,settings.facilitator_percentage,investment_brought from ranked;
 end if;
end;
$$;
revoke all on function private.allocate_project_remuneration(uuid) from public,anon,authenticated;

create function private.allocate_completed_remuneration() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 perform private.allocate_project_remuneration(new.project_id); return new;
end;
$$;
revoke all on function private.allocate_completed_remuneration() from public,anon,authenticated;
create trigger allocate_completed_remuneration after insert on public.project_remuneration
 for each row execute function private.allocate_completed_remuneration();
-- Older earnings are assigned exactly once when the initial split is saved.
insert into public.remuneration_allocations(project_id,recipient,amount)
 select project_id,'unallocated',investor_remuneration+company_remuneration from public.project_remuneration;

create function public.save_remuneration_split(p_company numeric,p_facilitators numeric) returns void
language plpgsql security definer set search_path='' as $$
declare initial boolean; item record;
begin
 if auth.uid() is null then raise exception 'Sign in to save remuneration percentages.'; end if;
 if p_company is null or p_facilitators is null or p_company not between 0 and 100 or p_facilitators not between 0 and 100
  or p_company<>round(p_company,2) or p_facilitators<>round(p_facilitators,2) or p_company+p_facilitators<>100 then
  raise exception 'Company and facilitator percentages must total 100, with at most two decimal places.';
 end if;
 -- Same order as completion: investment table, cash row, then split settings.
 lock table public.investments in share row exclusive mode;
 perform 1 from private.company_cash where id for update;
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
revoke all on function public.save_remuneration_split(numeric,numeric) from public,anon;
grant execute on function public.save_remuneration_split(numeric,numeric) to authenticated;

-- Remuneration is part of cash in hand until paid out. Older migrations excluded
-- it from completion cash, so recognize existing unpaid earnings exactly once.
update private.company_cash set balance=balance+(select coalesce(sum(investor_remuneration+company_remuneration),0) from public.project_remuneration) where id;

create or replace function public.project_completion_cash(p_project_id uuid) returns numeric
language plpgsql security definer set search_path='' as $$
declare settlement jsonb; earned numeric; answer numeric;
begin
 if auth.uid() is null then raise exception 'Sign in to view completion cash.'; end if;
 settlement:=public.calculate_project_settlement(p_project_id);
 if settlement ? 'cash_return' then return (settlement->>'cash_return')::numeric; end if;
 select investor_remuneration+company_remuneration into earned from private.project_remuneration_amounts(p_project_id,(settlement->>'net_result')::numeric);
 select coalesce(sum(amount),0) into answer from public.project_expenses where project_id=p_project_id and expense_type<>'tax';
 answer:=answer+earned+(select coalesce(sum((e->>'allocation')::numeric),0) from jsonb_array_elements(settlement->'rows') e where e->>'id'<>'unallocated')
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
 select coalesce(sum(amount),0) into returned from public.project_expenses where project_id=new.id and expense_type<>'tax';
 returned:=returned+earned+(select coalesce(sum((e->>'allocation')::numeric),0) from jsonb_array_elements(new.investor_settlement->'rows') e where e->>'id'<>'unallocated');
 select coalesce(sum(amount),0) into received from public.project_installments where project_id=new.id;
 adjustment:=returned-received;
 update private.company_cash set balance=balance+adjustment where id and (adjustment>=0 or balance+adjustment>=0);
 if not found then raise exception 'Insufficient cash to settle project allocations. Add funds before completing.'; end if;
 new.investor_settlement:=new.investor_settlement||jsonb_build_object('cash_return',adjustment,'total_cash_return',returned,'installments_received',received,'remuneration_in_cash',earned);
 return new;
end;
$$;

create function public.withdraw_remuneration(p_id uuid,p_recipient text,p_facilitator_id uuid,p_amount numeric,p_date date,p_note text default '')
returns public.remuneration_withdrawals language plpgsql security definer set search_path='' as $$
declare previous public.remuneration_withdrawals; earned numeric; paid numeric; result public.remuneration_withdrawals;
begin
 if auth.uid() is null then raise exception 'Sign in to withdraw remuneration.'; end if;
 if p_id is null or p_recipient is null or p_recipient not in ('company','facilitator') or
  (p_recipient='company' and p_facilitator_id is not null) or (p_recipient='facilitator' and p_facilitator_id is null) then raise exception 'Choose the company or a facilitator.'; end if;
 if p_amount is null or p_amount<=0 or p_amount::text in ('NaN','Infinity','-Infinity') or p_amount<>round(p_amount,2) or p_date is null or p_date>(statement_timestamp() at time zone 'Asia/Kabul')::date then
  raise exception 'Enter a positive amount with at most two decimal places and a valid withdrawal date.';
 end if;
 perform 1 from private.company_cash where id for update;
 perform 1 from public.remuneration_split_settings where id for update;
 select * into previous from public.remuneration_withdrawals where id=p_id;
 if found then
  if previous.recipient<>p_recipient or previous.facilitator_id is distinct from p_facilitator_id or previous.amount<>p_amount or previous.withdrawal_date<>p_date or previous.note<>coalesce(trim(p_note),'') then
   raise exception 'This payment ID already belongs to another withdrawal.';
  end if;
  return previous;
 end if;
 select coalesce(sum(amount),0) into earned from public.remuneration_allocations where recipient=p_recipient and facilitator_id is not distinct from p_facilitator_id;
 select coalesce(sum(amount),0) into paid from public.remuneration_withdrawals where recipient=p_recipient and facilitator_id is not distinct from p_facilitator_id;
 if p_amount>earned-paid then raise exception 'Withdrawal exceeds this recipient''s unpaid remuneration balance.'; end if;
 update private.company_cash set balance=balance-p_amount where id and balance>=p_amount;
 if not found then raise exception 'Withdrawal exceeds available cash.'; end if;
 insert into public.remuneration_withdrawals(id,recipient,facilitator_id,amount,withdrawal_date,note)
  values(p_id,p_recipient,p_facilitator_id,p_amount,p_date,coalesce(trim(p_note),'')) returning * into result;
 return result;
end;
$$;
revoke all on function public.withdraw_remuneration(uuid,text,uuid,numeric,date,text) from public,anon;
grant execute on function public.withdraw_remuneration(uuid,text,uuid,numeric,date,text) to authenticated;

create function public.remuneration_distribution_status() returns jsonb
language plpgsql security definer set search_path='' as $$
declare company jsonb; people jsonb; cash numeric; settings public.remuneration_split_settings; unallocated numeric;
begin
 if auth.uid() is null then raise exception 'Sign in to view remuneration distribution.'; end if;
 select balance into cash from private.company_cash where id;
 select * into settings from public.remuneration_split_settings where id;
 select coalesce(sum(amount),0) into unallocated from public.remuneration_allocations where recipient='unallocated';
 with amounts as (
  select coalesce((select sum(amount) from public.remuneration_allocations where recipient='company'),0) earned,
   coalesce((select sum(amount) from public.remuneration_withdrawals where recipient='company'),0) paid
 ) select jsonb_build_object('earned',earned,'withdrawn',paid,'balance',earned-paid,'payable',greatest(least(earned-paid,cash),0)) into company from amounts;
 with amounts as (
  select f.id,f.first_name,f.last_name,
   coalesce((select sum(amount) from public.remuneration_allocations a where a.facilitator_id=f.id),0) earned,
   coalesce((select sum(amount) from public.remuneration_withdrawals w where w.facilitator_id=f.id),0) paid
  from public.facilitators f
 ) select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',concat_ws(' ',first_name,last_name),'earned',earned,'withdrawn',paid,
  'balance',earned-paid,'payable',greatest(least(earned-paid,cash),0)) order by last_name,first_name,id),'[]'::jsonb) into people from amounts;
 return jsonb_build_object('company_percentage',settings.company_percentage,'facilitator_percentage',settings.facilitator_percentage,
  'cash',cash,'company',company,'facilitators',people,'unallocated',unallocated,
  'withdrawn',(select coalesce(sum(amount),0) from public.remuneration_withdrawals),
  'balance',(select coalesce(sum(amount),0) from public.remuneration_allocations)-(select coalesce(sum(amount),0) from public.remuneration_withdrawals));
end;
$$;
revoke all on function public.remuneration_distribution_status() from public,anon;
grant execute on function public.remuneration_distribution_status() to authenticated;
