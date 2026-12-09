-- Lock expenses before investments so in-flight expense writes can finish before
-- cash reconciliation; completion only reads expenses and can finish its lock.
lock table public.project_expenses, public.investments in share row exclusive mode;

-- Restore partner cash previously deducted for projects that have not returned
-- completion cash. Settled projects already returned this principal, so their
-- old deduction and return cancel out and must not be credited again.
update private.company_cash set balance=balance+(
 select coalesce(sum(e.amount),0) from public.project_expenses e
 join public.projects p on p.id=e.project_id
 where e.funding_partner_id is not null and e.expense_type<>'tax'
 and not coalesce(p.investor_settlement ? 'cash_return',false)
) where id;

create or replace function private.track_company_cash() returns trigger
language plpgsql security definer set search_path = '' as $$
declare old_cash numeric := 0; new_cash numeric := 0; delta numeric;
begin
  if TG_TABLE_NAME = 'investments' then
    if TG_OP <> 'INSERT' and old.settlement_project_id is null then
      old_cash := coalesce(old.amount, 0) * case when old.kind = 'withdrawal' then -1 else 1 end;
    end if;
    if TG_OP <> 'DELETE' and new.settlement_project_id is null then
      new_cash := coalesce(new.amount, 0) * case when new.kind = 'withdrawal' then -1 else 1 end;
    end if;
  else
    if TG_OP <> 'INSERT' and old.expense_type <> 'tax' and old.funding_partner_id is null then old_cash := -coalesce(old.amount, 0); end if;
    if TG_OP <> 'DELETE' and new.expense_type <> 'tax' and new.funding_partner_id is null then new_cash := -coalesce(new.amount, 0); end if;
  end if;
  delta := new_cash - old_cash;
  if delta <> 0 then
    update private.company_cash set balance = balance + delta
      where id and (delta > 0 or balance + delta >= 0);
    if not found then raise exception 'Insufficient existing cash. Add funds or reduce the amount.'; end if;
  end if;
  return coalesce(new, old);
end;
$$;
create or replace function public.project_completion_cash(p_project_id uuid) returns numeric
language plpgsql security definer set search_path='' as $$
declare settlement jsonb; earned numeric; answer numeric;
begin
 if auth.uid() is null then raise exception 'Sign in to view completion cash.'; end if;
 settlement:=public.calculate_project_settlement(p_project_id);
 if settlement ? 'cash_return' then return (settlement->>'cash_return')::numeric; end if;
 select investor_remuneration+company_remuneration into earned from private.project_remuneration_amounts(p_project_id,(settlement->>'net_result')::numeric);
 select coalesce(sum(amount),0) into answer from public.project_expenses where project_id=p_project_id and expense_type<>'tax' and funding_partner_id is null;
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
 select coalesce(sum(amount),0) into returned from public.project_expenses where project_id=new.id and expense_type<>'tax' and funding_partner_id is null;
 returned:=returned+earned+(select coalesce(sum((e->>'allocation')::numeric),0) from jsonb_array_elements(new.investor_settlement->'rows') e where e->>'id'<>'unallocated');
 select coalesce(sum(amount),0) into received from public.project_installments where project_id=new.id;
 adjustment:=returned-received;
 update private.company_cash set balance=balance+adjustment where id and (adjustment>=0 or balance+adjustment>=0);
 if not found then raise exception 'Insufficient cash to settle project allocations. Add funds before completing.'; end if;
 new.investor_settlement:=new.investor_settlement||jsonb_build_object('cash_return',adjustment,'total_cash_return',returned,'installments_received',received,'remuneration_in_cash',earned);
 return new;
end;
$$;

