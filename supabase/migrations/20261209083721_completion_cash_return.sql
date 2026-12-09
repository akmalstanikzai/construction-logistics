-- Investor principal remains in investment balances during the project.
-- Return the cash spent plus only the result actually posted to investors.
create function public.project_completion_cash(p_project_id uuid) returns numeric
language sql security invoker set search_path = '' as $$
  select (select coalesce(sum(amount), 0) from public.project_expenses
            where project_id = p_project_id and expense_type <> 'tax')
       + (select coalesce(sum((entry->>'allocation')::numeric), 0)
          from jsonb_array_elements(public.calculate_project_settlement(p_project_id)->'rows') entry
          where entry->>'id' <> 'unallocated');
$$;
revoke all on function public.project_completion_cash(uuid) from public, anon;
grant execute on function public.project_completion_cash(uuid) to authenticated;

create function private.return_completed_project_cash() returns trigger
language plpgsql security definer set search_path = '' as $$
declare returned numeric;
begin
  if old.investor_settlement is not null or new.investor_settlement is null then return new; end if;
  if auth.uid() is null then raise exception 'Sign in to complete a project.'; end if;
  select coalesce(sum(amount), 0) into returned from public.project_expenses
    where project_id = new.id and expense_type <> 'tax';
  returned := returned + (select coalesce(sum((entry->>'allocation')::numeric), 0)
    from jsonb_array_elements(new.investor_settlement->'rows') entry where entry->>'id' <> 'unallocated');
  if returned < 0 then raise exception 'Project cash return cannot be negative.'; end if;
  update private.company_cash set balance = balance + returned where id;
  if not found then raise exception 'Company cash is not initialized.'; end if;
  new.investor_settlement := new.investor_settlement || jsonb_build_object('cash_return', returned);
  return new;
end;
$$;
revoke all on function private.return_completed_project_cash() from public, anon, authenticated;
-- Runs after zz_post_project_settlement, within the same completion transaction.
create trigger zzz_return_completed_project_cash before update on public.projects
  for each row execute function private.return_completed_project_cash();
-- No backfill: previously completed projects must not receive a second cash return.
