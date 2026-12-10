-- Serialize writes with Submit/Complete using the same project row lock.
-- Existing triggers already call this guard for expenses, expense types and
-- financial settings. Keep their names so all prior access paths stay covered.
create or replace function private.guard_completed_project_finances() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare pid uuid; project_status text; settled jsonb;
begin
  if TG_OP <> 'INSERT' then
    pid := old.project_id;
    select status, investor_settlement into project_status, settled
      from public.projects where id = pid for update;
    if project_status = 'completed' or settled is not null then
      raise exception 'Completed project finances are locked after investor balances are updated.';
    end if;
    if project_status <> 'in_progress' then
      raise exception 'Project expenses and financial settings are read-only after submission.';
    end if;
  end if;
  if TG_OP <> 'DELETE' then
    pid := new.project_id;
    select status, investor_settlement into project_status, settled
      from public.projects where id = pid for update;
    if project_status = 'completed' or settled is not null then
      raise exception 'Completed project finances are locked after investor balances are updated.';
    end if;
    if project_status <> 'in_progress' then
      raise exception 'Project expenses and financial settings are read-only after submission.';
    end if;
  end if;
  return coalesce(new, old);
end;
$$;
revoke all on function private.guard_completed_project_finances() from public, anon, authenticated;

-- Expense attachments are part of the submitted record. Check both OLD and NEW
-- so an attachment cannot be detached or reassigned to evade the lock. General
-- project documents remain available under their existing rules.
create function private.guard_submitted_expense_documents() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare project_status text; settled jsonb;
begin
  if TG_OP <> 'INSERT' and old.expense_id is not null then
    select status, investor_settlement into project_status, settled
      from public.projects where id = old.project_id for update;
    if project_status <> 'in_progress' or settled is not null then
      raise exception 'Expense attachments are read-only after submission.';
    end if;
  end if;
  if TG_OP <> 'DELETE' and new.expense_id is not null then
    select status, investor_settlement into project_status, settled
      from public.projects where id = new.project_id for update;
    if project_status <> 'in_progress' or settled is not null then
      raise exception 'Expense attachments are read-only after submission.';
    end if;
  end if;
  return coalesce(new, old);
end;
$$;
revoke all on function private.guard_submitted_expense_documents() from public, anon, authenticated;
create trigger aa_guard_submitted_expense_documents
  before insert or update or delete on public.project_documents
  for each row execute function private.guard_submitted_expense_documents();

-- Parent deletion would otherwise cascade after the parent row disappears,
-- bypassing the child guard's status lookup and deleting submitted expenses.
create function private.guard_submitted_project_deletion() returns trigger
language plpgsql security invoker set search_path = '' as $$
begin
  if old.status = 'submitted' then
    raise exception 'Submitted projects cannot be deleted because their expenses are locked.';
  end if;
  return old;
end;
$$;
revoke all on function private.guard_submitted_project_deletion() from public, anon, authenticated;
create trigger aa_guard_submitted_project_deletion before delete on public.projects
  for each row execute function private.guard_submitted_project_deletion();
