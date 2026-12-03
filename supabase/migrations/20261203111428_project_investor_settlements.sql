-- Completion is one database transaction: calculate, freeze, and post once.
alter table public.projects add column investor_settlement jsonb;
alter table public.investments add column settlement_project_id uuid
  references public.projects(id) on delete restrict;
create unique index investments_project_settlement_once
  on public.investments(settlement_project_id, investor_id) where settlement_project_id is not null;

-- No client INSERT/UPDATE grant is added for either server-owned column.
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create function public.calculate_project_settlement(p_project_id uuid, p_shares jsonb default null)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  p public.projects; rates public.project_financial_settings; shares jsonb;
  revenue numeric; recorded numeric; guarantee numeric; funded numeric; tax numeric := 0;
  result numeric; pool numeric; profit numeric; guarantee_profit numeric; investment_profit numeric;
  charity numeric; after_charity numeric; remuneration numeric; company_loss numeric;
  allocations jsonb; answer jsonb; tax_on boolean; default_remuneration numeric;
begin
  select * into p from public.projects where id = p_project_id;
  if not found then raise exception 'Project not found.'; end if;
  if p.investor_settlement is not null then return p.investor_settlement; end if;
  if p.project_base is null or p.project_base not in ('Murabeha', 'Muzarebah', 'Musharekah') then
    raise exception 'Select a supported project base before submitting or completing.';
  end if;
  if p.total_price is null then raise exception 'Set the project total price before submitting or completing.'; end if;
  shares := coalesce(p_shares, public.project_investor_shares(p_project_id));
  if shares ? 'unavailable' then raise exception '%', shares->>'unavailable'; end if;
  select * into rates from public.project_financial_settings where project_id = p_project_id;
  default_remuneration := case when p.project_base = 'Muzarebah' then 15 else 20 end;
  revenue := round(p.total_price, 2);
  select coalesce(sum(amount) filter (where expense_type <> 'security'), 0),
    coalesce(sum(amount) filter (where expense_type = 'security'), 0), coalesce(sum(amount), 0)
    into recorded, guarantee, funded from public.project_expenses where project_id = p_project_id;
  select exists(select 1 from public.project_expense_types where project_id = p_project_id and expense_type = 'tax' and enabled) into tax_on;
  if tax_on then tax := round(revenue * coalesce(rates.tax_percentage, 0) / 100, 2); end if;
  result := round(revenue - recorded - tax, 2);
  if p.project_base = 'Musharekah' then
    if funded = 0 and result <> 0 then raise exception 'Record funded expenses before allocating a Musharekah result.'; end if;
    -- Round funding-source allocations first, exactly as the expense funding table.
    with sources as (
      select '' as id, coalesce(sum(amount), 0) as amount from public.project_expenses where project_id = p_project_id and funding_partner_id is null
      union all
      select pp.partner_id::text, coalesce(sum(e.amount), 0) from public.project_partners pp
        left join public.project_expenses e on e.project_id = pp.project_id and e.funding_partner_id = pp.partner_id
        where pp.project_id = p_project_id group by pp.partner_id
    ), exact as (
      select *, case when funded > 0 then abs(result) * 100 * amount / funded else 0 end as cents from sources
    ), ranked as (
      select *, row_number() over (order by cents - floor(cents) desc, id) as rank,
        abs(result) * 100 - sum(floor(cents)) over () as remaining from exact
    ) select (floor(cents) + case when rank <= remaining then 1 else 0 end) / 100 * sign(result)
      into pool from ranked where id = '';
  elsif result < 0 then
    company_loss := case when p.project_base = 'Muzarebah' and coalesce(rates.company_shares_loss, false)
      then round(abs(result) * coalesce(rates.company_loss_percentage, 50) / 100, 2) else 0 end;
    pool := result + company_loss;
  else
    profit := result;
    if p.project_base = 'Muzarebah' then
      guarantee_profit := case when recorded + tax + guarantee > 0 then round(profit * guarantee / (recorded + tax + guarantee), 2) else 0 end;
      investment_profit := round((profit - guarantee_profit) / 2, 2);
      profit := guarantee_profit + investment_profit;
    end if;
    charity := round(profit * coalesce(rates.charity_percentage, 2.5) / 100, 2);
    after_charity := profit - charity;
    remuneration := round(after_charity * coalesce(rates.investor_percentage, default_remuneration) / 100, 2);
    pool := after_charity - remuneration;
  end if;
  -- Largest remainder rounding keeps the investor pool exact to the cent.
  with weights as (
    select value->>'id' as id, value->>'name' as name, (value->>'weighted_percentage')::numeric as percentage, ordinality as position
    from jsonb_array_elements(shares->'rows') with ordinality
    union all
    select 'unallocated', 'Unallocated (no invested balance)',
      (shares->>'unallocated_percentage')::numeric, 2147483647
      where (shares->>'unallocated_percentage')::numeric > 0
  ), exact as (
    select *, abs(pool) * 100 * percentage / nullif(sum(percentage) over (), 0) as cents from weights
  ), ranked as (
    select *, row_number() over (order by cents - floor(cents) desc, position) as rank,
      abs(pool) * 100 - sum(floor(cents)) over () as remaining from exact
  ), allocated as (
    select *, coalesce((floor(cents) + case when rank <= remaining then 1 else 0 end) / 100 * sign(pool), 0) as allocation from ranked
  ), balances as (
    select a.id, a.name, a.percentage, a.position, a.allocation,
      case when a.id = 'unallocated' then null else coalesce(sum(case when t.kind='withdrawal' then -t.amount else t.amount end), 0) end as current_balance,
      case when a.id = 'unallocated' then null else coalesce(sum(case when t.kind='withdrawal' then -t.amount else t.amount end)
        filter (where t.investment_date <= (statement_timestamp() at time zone 'Asia/Kabul')::date), 0) end as effective_balance,
      case when a.id = 'unallocated' then true else exists(select 1 from public.investors i where i.id::text = a.id) end as investor_exists
    from allocated a left join public.investments t on t.investor_id::text = a.id
    group by a.id, a.name, a.percentage, a.position, a.allocation
  ) select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'percentage', percentage, 'allocation', allocation,
      'current_balance', current_balance, 'balance_after', current_balance + allocation,
      'can_post', id = 'unallocated' or allocation = 0 or (investor_exists and current_balance + allocation >= 0 and effective_balance + allocation >= 0)) order by position), '[]'::jsonb)
    into allocations from balances;
  answer := jsonb_build_object('project_id', p.id, 'project_name', p.name, 'project_base', p.project_base,
    'net_result', result, 'investor_pool', pool, 'start_date', shares->>'start_date', 'through_date', shares->>'through_date',
    'posting_date', (statement_timestamp() at time zone 'Asia/Kabul')::date, 'rows', allocations);
  -- Compare the server token rather than client-round-tripped decimal weights.
  return answer || jsonb_build_object('preview_token', md5(answer::text));
end;
$$;
revoke all on function public.calculate_project_settlement(uuid, jsonb) from public, anon;
grant execute on function public.calculate_project_settlement(uuid, jsonb) to authenticated;

-- Protect the authoritative completion entries against edits and cascading deletion.
create function private.protect_settlement_entry() returns trigger
language plpgsql security invoker set search_path = '' as $$
begin
  if old.settlement_project_id is not null then
    raise exception 'Project profit and loss entries are permanent and cannot be edited or deleted.';
  end if;
  return coalesce(new, old);
end;
$$;
revoke all on function private.protect_settlement_entry() from public, anon, authenticated;
create trigger protect_settlement_entry before update or delete on public.investments
  for each row execute function private.protect_settlement_entry();

-- Every financial mutation locks its project before proceeding. Completion holds
-- the same row lock, so concurrent expense/settings changes cannot slip through.
create function private.guard_completed_project_finances() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare pid uuid; settled jsonb;
begin
  if TG_OP <> 'INSERT' then
    pid := old.project_id;
    select investor_settlement into settled from public.projects where id = pid for update;
    if settled is not null then raise exception 'Completed project finances are locked after investor balances are updated.'; end if;
  end if;
  if TG_OP <> 'DELETE' then
    pid := new.project_id;
    select investor_settlement into settled from public.projects where id = pid for update;
    if settled is not null then raise exception 'Completed project finances are locked after investor balances are updated.'; end if;
  end if;
  return coalesce(new, old);
end;
$$;
revoke all on function private.guard_completed_project_finances() from public, anon, authenticated;
create trigger aa_guard_completed_expenses before insert or update or delete on public.project_expenses
  for each row execute function private.guard_completed_project_finances();
create trigger aa_guard_completed_settings before insert or update or delete on public.project_financial_settings
  for each row execute function private.guard_completed_project_finances();
create trigger aa_guard_completed_expense_types before insert or update or delete on public.project_expense_types
  for each row execute function private.guard_completed_project_finances();

-- Only this internal trigger can write the settlement column on investments.
-- Existing staff share company-wide project access. auth.uid() is still required;
-- the private function has no client EXECUTE grant or exposed RPC endpoint.
create function private.post_project_settlement() returns trigger
language plpgsql security definer set search_path = '' as $$
declare settlement jsonb; entry jsonb;
begin
  if TG_OP = 'DELETE' then
    if old.investor_settlement is not null then raise exception 'A settled project cannot be deleted.'; end if;
    return old;
  end if;
  if TG_OP = 'UPDATE' and old.investor_settlement is not null then
    if new.status <> 'completed' or new.total_price is distinct from old.total_price or new.project_base is distinct from old.project_base then
      raise exception 'Completed project finances are locked after investor balances are updated.';
    end if;
    new.investor_settlement := old.investor_settlement;
    return new;
  end if;
  new.investor_settlement := null;
  if new.status <> 'completed' then return new; end if;
  if TG_OP = 'UPDATE' and old.status = 'completed' then return new; end if; -- Legacy completion: never post retroactively.
  if TG_OP = 'INSERT' or old.status <> 'submitted' then raise exception 'Submit the project before completing it.'; end if;
  if auth.uid() is null then raise exception 'Sign in to complete a project.'; end if;
  lock table public.investments in share row exclusive mode;
  settlement := public.calculate_project_settlement(new.id, new.investor_share_snapshot);
  -- NEW may contain simultaneous edits; require separate save so the preview and
  -- posting are always based on the same persisted financial inputs.
  if new.total_price is distinct from old.total_price or new.project_base is distinct from old.project_base then
    raise exception 'Save project financial changes before completing.';
  end if;
  for entry in select value from jsonb_array_elements(settlement->'rows') loop
    if not (entry->>'can_post')::boolean then
      raise exception 'Cannot complete: % is missing or has insufficient balance for this loss.', entry->>'name';
    end if;
    if entry->>'id' <> 'unallocated' and (entry->>'allocation')::numeric <> 0 then
      insert into public.investments(investor_id, amount, kind, investment_date, note, settlement_project_id)
      values ((entry->>'id')::uuid, abs((entry->>'allocation')::numeric),
        case when (entry->>'allocation')::numeric < 0 then 'withdrawal' else 'deposit' end,
        (settlement->>'posting_date')::date,
        format('Project %s: %s (%s%% time-weighted share)', coalesce(new.name, new.code_number, new.id::text),
          case when (entry->>'allocation')::numeric < 0 then 'loss' else 'profit' end, round((entry->>'percentage')::numeric, 4)), new.id);
    end if;
  end loop;
  new.investor_settlement := settlement || jsonb_build_object('posted_at', statement_timestamp());
  return new;
end;
$$;
revoke all on function private.post_project_settlement() from public, anon, authenticated;
-- Alphabetical trigger order: the existing freeze trigger saves ownership first.
create trigger zz_post_project_settlement before insert or update or delete on public.projects
  for each row execute function private.post_project_settlement();

create function public.change_project_status(p_project_id uuid, p_status text, p_expected jsonb)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare p public.projects; preview jsonb;
begin
  if p_status not in ('submitted', 'completed') then raise exception 'Choose Submit or Complete.'; end if;
  select * into p from public.projects where id = p_project_id for update;
  if not found then raise exception 'Project not found.'; end if;
  if p_status = 'completed' and p.investor_settlement is not null then return p.investor_settlement; end if;
  if p_status = 'submitted' and p.status = 'submitted' then return public.calculate_project_settlement(p.id); end if;
  if (p_status = 'submitted' and p.status <> 'in_progress') or (p_status = 'completed' and p.status <> 'submitted') then
    raise exception 'Project status has changed. Refresh the project.';
  end if;
  lock table public.investments in share row exclusive mode;
  preview := public.calculate_project_settlement(p.id);
  if p_expected is null or (p_expected->>'preview_token') is distinct from (preview->>'preview_token') then
    raise exception 'The investor amounts have changed. Refresh the preview before continuing.';
  end if;
  update public.projects set status = p_status where id = p.id;
  return public.calculate_project_settlement(p.id);
end;
$$;
revoke all on function public.change_project_status(uuid, text, jsonb) from public, anon;
grant execute on function public.change_project_status(uuid, text, jsonb) to authenticated;

-- Acquire the investment lock before the investor row lock, matching settlement
-- posting. Otherwise a simultaneous withdrawal can deadlock on the ledger FK.
create or replace function public.withdraw_investment(p_investor_id uuid, p_amount numeric, p_date date, p_note text)
returns public.investments language plpgsql security definer set search_path = '' as $$
declare balance numeric; result public.investments;
begin
  if auth.uid() is null then raise exception 'Sign in to withdraw investment.'; end if;
  if p_amount is null or p_amount <= 0 or p_date is null then raise exception 'Enter an amount greater than zero and a date.'; end if;
  lock table public.investments in share row exclusive mode;
  perform 1 from public.investors where id = p_investor_id for update;
  if not found then raise exception 'Investor not found.'; end if;
  select coalesce(sum(case when kind='withdrawal' then -amount else amount end), 0) into balance
    from public.investments where investor_id = p_investor_id;
  if p_amount > balance then raise exception 'Withdrawal exceeds the available investment balance.'; end if;
  insert into public.investments(investor_id, amount, investment_date, note, kind)
    values(p_investor_id, p_amount, p_date, coalesce(trim(p_note), ''), 'withdrawal') returning * into result;
  return result;
end;
$$;
