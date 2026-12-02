-- The snapshot is written only by the project status trigger, never by the client.
alter table public.projects add column investor_share_snapshot jsonb;

create function public.calculate_investor_shares(p_start date, p_end date)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare answer jsonb;
begin
  if p_start is null or p_end < p_start then
    raise exception 'Set a project start date on or before today before submitting.';
  end if;
  with boundaries as (
    select p_start as day union select p_end + 1
    union select investment_date from public.investments where investment_date > p_start and investment_date <= p_end
  ), periods as (
    select day, lead(day) over (order by day) - day as days from boundaries
  ), balances as (
    select p.day, p.days, i.id, i.first_name || ' ' || i.last_name as name,
      coalesce(sum(case when t.kind = 'withdrawal' then -t.amount else t.amount end), 0) as balance
    from periods p cross join public.investors i
    left join public.investments t on t.investor_id = i.id and t.investment_date <= p.day
    where p.days is not null group by p.day, p.days, i.id, i.first_name, i.last_name
  ), shares as (
    select *, coalesce(balance / nullif(sum(balance) over (partition by day), 0), 0) as share from balances
  ), per_investor as (
    select id, name, sum(share * days) / (p_end - p_start + 1) * 100 as weighted_percentage,
      coalesce(max(balance) filter (where day = (select max(day) from periods where days is not null)), 0) as balance,
      coalesce(max(share) filter (where day = (select max(day) from periods where days is not null)), 0) * 100 as current_percentage
    from shares group by id, name
  )
  select jsonb_build_object('start_date', p_start, 'through_date', p_end, 'days', p_end - p_start + 1,
    'rows', coalesce((select jsonb_agg(to_jsonb(r) order by name, id) from per_investor r), '[]'::jsonb),
    'invalid_balance', exists(select 1 from balances where balance < 0),
    'unallocated_percentage', greatest(0, 100 - coalesce((select sum(weighted_percentage) from per_investor), 0))) into answer;
  if (answer->>'invalid_balance')::boolean then
    raise exception 'An investor has a negative historical balance. Correct deposit or withdrawal dates before calculating project shares.';
  end if;
  return answer - 'invalid_balance';
end;
$$;
revoke all on function public.calculate_investor_shares(date, date) from public, anon;
grant execute on function public.calculate_investor_shares(date, date) to authenticated;

create function public.freeze_project_investor_shares()
returns trigger language plpgsql security invoker set search_path = '' as $$
declare today date := (statement_timestamp() at time zone 'Asia/Kabul')::date;
begin
  if TG_OP = 'UPDATE' and old.investor_share_snapshot is not null then
    if new.status = 'in_progress' or new.start_date is distinct from old.start_date then
      raise exception 'Submitted investor shares are frozen. The project cannot be reopened or its start date changed.';
    end if;
    new.investor_share_snapshot := old.investor_share_snapshot;
  elsif new.status in ('submitted', 'completed') and
      (TG_OP = 'INSERT' or old.status = 'in_progress') then
    -- Serialize the snapshot with investment writes, including backdated changes.
    lock table public.investments in share mode;
    new.investor_share_snapshot := public.calculate_investor_shares(new.start_date, today)
      || jsonb_build_object('submitted_at', statement_timestamp(),
        'investments', coalesce((select jsonb_agg(to_jsonb(t) order by t.investment_date, t.id)
          from public.investments t where t.investment_date <= today), '[]'::jsonb));
  else
    new.investor_share_snapshot := null;
  end if;
  return new;
end;
$$;
create trigger freeze_project_investor_shares before insert or update on public.projects
  for each row execute function public.freeze_project_investor_shares();

create function public.project_investor_shares(p_project_id uuid)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare p public.projects; today date := (statement_timestamp() at time zone 'Asia/Kabul')::date;
begin
  select * into p from public.projects where id = p_project_id;
  if not found then raise exception 'Project not found.'; end if;
  if p.investor_share_snapshot is not null then return p.investor_share_snapshot; end if;
  if p.status <> 'in_progress' then
    return jsonb_build_object('unavailable', 'This project was submitted before investor snapshots were introduced. Its submission history cannot be reconstructed reliably.');
  end if;
  if p.start_date is null or p.start_date > today then
    return jsonb_build_object('unavailable', 'Investor tracking begins on the project start date. Set a start date on or before today to see shares.');
  end if;
  return public.calculate_investor_shares(p.start_date, today);
end;
$$;
revoke all on function public.project_investor_shares(uuid) from public, anon;
grant execute on function public.project_investor_shares(uuid) to authenticated;
