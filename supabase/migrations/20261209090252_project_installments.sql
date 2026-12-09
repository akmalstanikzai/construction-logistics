create table public.project_installments (
  id uuid primary key,
  project_id uuid not null references public.projects(id) on delete restrict,
  amount numeric(18,2) not null check (amount > 0 and amount::text not in ('NaN', 'Infinity', '-Infinity')),
  received_date date not null,
  note text not null default '',
  created_by uuid not null default auth.uid() references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);
create index project_installments_project_idx on public.project_installments(project_id);
alter table public.project_installments enable row level security;
revoke all on public.project_installments from public, anon, authenticated;
grant select on public.project_installments to authenticated;
grant insert (id, project_id, amount, received_date, note) on public.project_installments to authenticated;
-- Company staff share the same project register, matching existing project access.
create policy "Company users can read installments" on public.project_installments for select to authenticated using (true);
create policy "Company users can record installments" on public.project_installments for insert to authenticated
  with check (created_by = (select auth.uid()));

create function private.receive_project_installment() returns trigger
language plpgsql security definer set search_path = '' as $$
declare p public.projects; received numeric;
begin
  if auth.uid() is null then raise exception 'Sign in to record an installment.'; end if;
  select * into p from public.projects where id = new.project_id for update;
  if not found then raise exception 'Project not found.'; end if;
  if p.status <> 'submitted' or p.investor_settlement is not null then
    raise exception 'Installments can only be received for submitted projects.';
  end if;
  if p.total_price is null then raise exception 'Set the project total price before receiving installments.'; end if;
  if new.received_date > (statement_timestamp() at time zone 'Asia/Kabul')::date then
    raise exception 'The receipt date cannot be in the future.';
  end if;
  select coalesce(sum(amount), 0) into received from public.project_installments where project_id = new.project_id;
  if received + new.amount > p.total_price then raise exception 'Installment exceeds the remaining project amount.'; end if;
  update private.company_cash set balance = balance + new.amount where id;
  if not found then raise exception 'Company cash is not initialized.'; end if;
  return new;
end;
$$;
revoke all on function private.receive_project_installment() from public, anon, authenticated;
create trigger receive_project_installment before insert on public.project_installments
  for each row execute function private.receive_project_installment();

-- A stable client-generated receipt ID makes retries safe, including a lost response.
create function public.record_project_installment(p_id uuid, p_project_id uuid, p_amount numeric, p_date date, p_note text default '')
returns public.project_installments language plpgsql security invoker set search_path = '' as $$
declare receipt public.project_installments;
begin
  if auth.uid() is null then raise exception 'Sign in to record an installment.'; end if;
  if p_id is null or p_amount is null or p_amount <= 0 or p_amount::text in ('NaN', 'Infinity', '-Infinity') or p_amount <> round(p_amount, 2) or p_date is null then
    raise exception 'Enter a positive amount with at most two decimal places and a receipt date.';
  end if;
  -- Project lock serializes receipts and completion before looking for retries.
  perform 1 from public.projects where id = p_project_id for update;
  if not found then raise exception 'Project not found.'; end if;
  select * into receipt from public.project_installments where id = p_id;
  if found then
    if receipt.project_id <> p_project_id or receipt.amount <> p_amount or receipt.received_date <> p_date or receipt.note <> coalesce(trim(p_note), '') then
      raise exception 'This receipt ID already belongs to a different installment.';
    end if;
    return receipt;
  end if;
  insert into public.project_installments(id, project_id, amount, received_date, note)
    values(p_id, p_project_id, p_amount, p_date, coalesce(trim(p_note), '')) returning * into receipt;
  return receipt;
end;
$$;
revoke all on function public.record_project_installment(uuid, uuid, numeric, date, text) from public, anon;
grant execute on function public.record_project_installment(uuid, uuid, numeric, date, text) to authenticated;

create function private.guard_installment_project() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare received numeric;
begin
  select coalesce(sum(amount), 0) into received from public.project_installments where project_id = old.id;
  if received > 0 and (new.total_price is null or new.total_price < received) then
    raise exception 'Project total cannot be less than installments already received.';
  end if;
  return new;
end;
$$;
revoke all on function private.guard_installment_project() from public, anon, authenticated;
create trigger guard_installment_project before update on public.projects
  for each row execute function private.guard_installment_project();

create or replace function public.project_completion_cash(p_project_id uuid) returns numeric
language sql security invoker set search_path = '' as $$
  select (select coalesce(sum(amount), 0) from public.project_expenses where project_id = p_project_id and expense_type <> 'tax')
       + (select coalesce(sum((entry->>'allocation')::numeric), 0)
          from jsonb_array_elements(public.calculate_project_settlement(p_project_id)->'rows') entry where entry->>'id' <> 'unallocated')
       - (select coalesce(sum(amount), 0) from public.project_installments where project_id = p_project_id);
$$;

create or replace function private.return_completed_project_cash() returns trigger
language plpgsql security definer set search_path = '' as $$
declare returned numeric; received numeric; adjustment numeric;
begin
  if old.investor_settlement is not null or new.investor_settlement is null then return new; end if;
  if auth.uid() is null then raise exception 'Sign in to complete a project.'; end if;
  select coalesce(sum(amount), 0) into returned from public.project_expenses where project_id = new.id and expense_type <> 'tax';
  returned := returned + (select coalesce(sum((entry->>'allocation')::numeric), 0)
    from jsonb_array_elements(new.investor_settlement->'rows') entry where entry->>'id' <> 'unallocated');
  if returned < 0 then raise exception 'Project cash return cannot be negative.'; end if;
  select coalesce(sum(amount), 0) into received from public.project_installments where project_id = new.id;
  adjustment := returned - received;
  -- A fully received gross price can exceed the investor cash return, because
  -- tax, company/partner shares, and charity are allocated at final settlement.
  update private.company_cash set balance = balance + adjustment
    where id and (adjustment >= 0 or balance + adjustment >= 0);
  if not found then raise exception 'Insufficient cash to settle project allocations. Add funds before completing.'; end if;
  new.investor_settlement := new.investor_settlement || jsonb_build_object(
    'cash_return', adjustment, 'total_cash_return', returned, 'installments_received', received);
  return new;
end;
$$;
