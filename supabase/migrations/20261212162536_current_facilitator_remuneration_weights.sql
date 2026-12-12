-- Use the same current balance shown in the facilitator register. The legacy
-- snapshot key investment_brought now stores the balance used as the weight.
-- Already allocated earnings and payment history are deliberately preserved.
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
    coalesce((select jsonb_agg(jsonb_build_object('facilitator_id',facilitator_id,'investment_brought',investment_balance) order by facilitator_id) from public.facilitator_investment_totals() f where investment_balance>0),'[]'::jsonb)
   from private.project_remuneration_amounts(new.id,(new.investor_settlement->>'net_result')::numeric) a;
 end if;
 return new;
end;
$$;

create or replace function public.save_remuneration_split(p_company numeric,p_facilitators numeric) returns void
language plpgsql security definer set search_path='' as $$
declare initial boolean; item record;
begin
 if auth.uid() is null then raise exception 'Sign in to save remuneration percentages.'; end if;
 if p_company is null or p_facilitators is null or p_company not between 0 and 100 or p_facilitators not between 0 and 100
  or p_company<>round(p_company,2) or p_facilitators<>round(p_facilitators,2) or p_company+p_facilitators<>100 then
  raise exception 'Manager and facilitator percentages must total 100, with at most two decimal places.';
 end if;
 -- This row serializes allocations, settings and payments independently of cash.
 select company_percentage is null into initial from public.remuneration_split_settings where id for update;
 update public.remuneration_split_settings set company_percentage=p_company,facilitator_percentage=p_facilitators,updated_at=statement_timestamp() where id;
 if initial then
  -- Existing earnings are divided using balances at the time of the first split.
  update public.project_remuneration set facilitator_snapshot=coalesce(
   (select jsonb_agg(jsonb_build_object('facilitator_id',facilitator_id,'investment_brought',investment_balance) order by facilitator_id)
    from public.facilitator_investment_totals() where investment_balance>0),'[]'::jsonb);
  delete from public.remuneration_allocations where recipient='unallocated';
  for item in select project_id from public.project_remuneration loop
   perform private.allocate_project_remuneration(item.project_id);
  end loop;
 end if;
end;
$$;

create or replace function public.pay_remuneration(p_id uuid,p_recipient text,p_facilitator_id uuid,p_amount numeric,p_date date,p_note text default '')
returns public.remuneration_withdrawals language plpgsql security definer set search_path='' as $$
declare previous public.remuneration_withdrawals; earned numeric; paid numeric; result public.remuneration_withdrawals;
begin
 if auth.uid() is null then raise exception 'Sign in to pay remuneration.'; end if;
 if p_id is null or p_recipient is null or p_recipient not in ('company','facilitator') or
  (p_recipient='company' and p_facilitator_id is not null) or (p_recipient='facilitator' and p_facilitator_id is null) then raise exception 'Choose the Manager or a facilitator.'; end if;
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

revoke all on function private.record_completed_remuneration() from public,anon,authenticated;
