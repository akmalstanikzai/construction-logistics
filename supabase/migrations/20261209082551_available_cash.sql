-- Serialize cash changes through a single private row. Existing records seed cash;
-- settlement entries change investment balances but are not cash receipts/payments.
lock table public.investments, public.project_expenses in share row exclusive mode;
create table private.company_cash (
  id boolean primary key default true check (id),
  balance numeric not null
);
alter table private.company_cash enable row level security;
revoke all on private.company_cash from public, anon, authenticated;
insert into private.company_cash(id, balance)
select true,
  (select coalesce(sum(case when kind = 'withdrawal' then -amount else amount end), 0)
    from public.investments where settlement_project_id is null)
  - (select coalesce(sum(amount), 0) from public.project_expenses where expense_type <> 'tax');

-- Only triggers may maintain this row; the atomic UPDATE rechecks the latest
-- committed balance after waiting for a concurrent writer, avoiding overspending.
create function private.track_company_cash() returns trigger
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
    if TG_OP <> 'INSERT' and old.expense_type <> 'tax' then old_cash := -coalesce(old.amount, 0); end if;
    if TG_OP <> 'DELETE' and new.expense_type <> 'tax' then new_cash := -coalesce(new.amount, 0); end if;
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
revoke all on function private.track_company_cash() from public, anon, authenticated;
create trigger investments_track_cash after insert or update or delete on public.investments
  for each row execute function private.track_company_cash();
create trigger expenses_track_cash after insert or update or delete on public.project_expenses
  for each row execute function private.track_company_cash();

create function public.available_cash() returns numeric
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Sign in to view available cash.'; end if;
  return (select balance from private.company_cash where id);
end;
$$;
revoke all on function public.available_cash() from public, anon;
grant execute on function public.available_cash() to authenticated;
