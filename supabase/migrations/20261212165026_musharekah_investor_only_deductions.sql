-- Round gross funding shares before applying deductions to the investors only.
-- Existing completed settlements and remuneration records are preserved.
create function public.musharekah_investor_result(p_project_id uuid, p_result numeric)
returns numeric language sql security invoker set search_path='' as $$
    with sources as (
      select '' as id, coalesce(sum(amount), 0) as amount from public.project_expenses where project_id = p_project_id and funding_partner_id is null
      union all
      select pp.partner_id::text, coalesce(sum(e.amount), 0) from public.project_partners pp
        left join public.project_expenses e on e.project_id = pp.project_id and e.funding_partner_id = pp.partner_id
        where pp.project_id = p_project_id group by pp.partner_id
    ), exact as (
      select *, case when (select sum(amount) from sources) > 0 then abs(p_result) * 100 * amount / (select sum(amount) from sources) else 0 end as cents from sources
    ), ranked as (
      select *, row_number() over (order by cents - floor(cents) desc, id) as rank,
        case when (select sum(amount) from sources)>0 then abs(p_result) * 100 - sum(floor(cents)) over () else 0 end as remaining from exact
    ) select (floor(cents) + case when rank <= remaining then 1 else 0 end) / 100 * sign(p_result)
      from ranked where id = '';
$$;
revoke all on function public.musharekah_investor_result(uuid,numeric) from public,anon;
grant execute on function public.musharekah_investor_result(uuid,numeric) to authenticated;

create or replace function public.calculate_project_settlement(p_project_id uuid, p_shares jsonb default null)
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
    pool := public.musharekah_investor_result(p_project_id,result);
    if pool > 0 then
      charity := round(pool * coalesce(rates.charity_percentage, 2.5) / 100, 2);
      after_charity := pool - charity;
      remuneration := round(after_charity * coalesce(rates.investor_percentage, 20) / 100, 2);
      pool := after_charity - remuneration;
    end if;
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
    'profit_deductions', true, 'musharekah_investor_deductions', p.project_base = 'Musharekah', 'net_result', result, 'investor_pool', pool, 'start_date', shares->>'start_date', 'through_date', shares->>'through_date',
    'posting_date', (statement_timestamp() at time zone 'Asia/Kabul')::date, 'rows', allocations);
  -- Compare the server token rather than client-round-tripped decimal weights.
  return answer || jsonb_build_object('preview_token', md5(answer::text));
end;
$$;
revoke all on function public.calculate_project_settlement(uuid, jsonb) from public, anon;
grant execute on function public.calculate_project_settlement(uuid, jsonb) to authenticated;


create or replace function private.project_remuneration_amounts(p_project_id uuid, p_result numeric)
returns table(investor_remuneration numeric, company_remuneration numeric)
language plpgsql security invoker set search_path = '' as $$
declare p public.projects; rates public.project_financial_settings; profit numeric;
 guarantee numeric; recorded numeric; tax numeric:=0; guarantee_profit numeric; investment_profit numeric:=0;
begin
 investor_remuneration:=0; company_remuneration:=0;
 select * into p from public.projects where id=p_project_id;
 if not found then raise exception 'Project not found.'; end if;
 if p_result <= 0 or p.project_base not in ('Murabeha','Muzarebah','Musharekah') then return next; return; end if;
 select * into rates from public.project_financial_settings where project_id=p_project_id;
 profit:=p_result;
 if p.project_base='Musharekah' then
  profit:=public.musharekah_investor_result(p_project_id,p_result);
 end if;
 if p.project_base='Muzarebah' then
  select coalesce(sum(amount) filter(where expense_type='security'),0), coalesce(sum(amount) filter(where expense_type<>'security'),0)
   into guarantee,recorded from public.project_expenses where project_id=p_project_id;
  if exists(select 1 from public.project_expense_types where project_id=p_project_id and expense_type='tax' and enabled) then
   tax:=round(p.total_price*coalesce(rates.tax_percentage,0)/100,2);
  end if;
  guarantee_profit:=case when recorded+tax+guarantee>0 then round(profit*guarantee/(recorded+tax+guarantee),2) else 0 end;
  investment_profit:=round((profit-guarantee_profit)/2,2);
  profit:=guarantee_profit+investment_profit;
  company_remuneration:=round((investment_profit-round(investment_profit*coalesce(rates.company_charity_percentage,2.5)/100,2))
   *coalesce(rates.company_remuneration_percentage,15)/100,2);
 end if;
 investor_remuneration:=round((profit-round(profit*coalesce(rates.charity_percentage,2.5)/100,2))
  *coalesce(rates.investor_percentage,case when p.project_base='Muzarebah' then 15 else 20 end)/100,2);
 return next;
end;
$$;
revoke all on function private.project_remuneration_amounts(uuid,numeric) from public,anon,authenticated;

