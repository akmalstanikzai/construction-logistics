create table public.facilitators (
 id uuid primary key default gen_random_uuid(),
 first_name text not null check (length(trim(first_name)) > 0),
 last_name text not null check (length(trim(last_name)) > 0),
 phone_number text not null check (length(trim(phone_number)) > 0),
 inheritor_name text not null check (length(trim(inheritor_name)) > 0),
 inheritor_phone_number text not null check (length(trim(inheritor_phone_number)) > 0),
 nic_r2_key text,
 created_by uuid not null default auth.uid() references auth.users(id) on delete restrict,
 created_at timestamptz not null default now()
);
create index facilitators_name_idx on public.facilitators(last_name, first_name);
alter table public.facilitators enable row level security;
revoke all on public.facilitators from public, anon, authenticated;
grant select, insert(first_name,last_name,phone_number,inheritor_name,inheritor_phone_number),
 update(first_name,last_name,phone_number,inheritor_name,inheritor_phone_number,nic_r2_key), delete on public.facilitators to authenticated;
-- Company users share the existing investor and people registers.
create policy "Company users can read facilitators" on public.facilitators for select to authenticated using (true);
create policy "Company users can add facilitators" on public.facilitators for insert to authenticated with check (created_by = (select auth.uid()));
create policy "Company users can update facilitators" on public.facilitators for update to authenticated using (true) with check (true);
create policy "Company users can delete facilitators" on public.facilitators for delete to authenticated using (true);
alter table public.investors add column facilitator_id uuid references public.facilitators(id) on delete restrict;
create index investors_facilitator_idx on public.investors(facilitator_id);
grant insert(facilitator_id), update(facilitator_id) on public.investors to authenticated;
-- Existing free-text facilitator names are retained until explicitly linked.

create function public.create_investor_with_registered_facilitator(
 p_first_name text, p_last_name text, p_contact_numbers text[], p_inheritor_name text,
 p_inheritor_contact_numbers text[], p_amount numeric, p_investment_date date, p_note text, p_facilitator_id uuid
) returns table(investor_id uuid, investment_id uuid)
language plpgsql security invoker set search_path = '' as $$
declare created record; facilitator_name text;
begin
 if p_facilitator_id is not null then
  select concat_ws(' ', first_name, last_name) into facilitator_name from public.facilitators where id=p_facilitator_id;
  if not found then raise exception 'Facilitator not found.'; end if;
 end if;
 select * into created from public.create_investor_with_facilitator(p_first_name,p_last_name,p_contact_numbers,p_inheritor_name,
  p_inheritor_contact_numbers,p_amount,p_investment_date,p_note,facilitator_name);
 update public.investors set facilitator_id=p_facilitator_id where id=created.investor_id;
 investor_id := created.investor_id; investment_id := created.investment_id; return next;
end;
$$;
revoke all on function public.create_investor_with_registered_facilitator(text,text,text[],text,text[],numeric,date,text,uuid) from public,anon;
grant execute on function public.create_investor_with_registered_facilitator(text,text,text[],text,text[],numeric,date,text,uuid) to authenticated;

create function public.update_investor_with_registered_facilitator(
 p_investor_id uuid, p_first_name text, p_last_name text, p_contact_numbers text[], p_inheritor_name text,
 p_inheritor_contact_numbers text[], p_facilitator_id uuid, p_keep_legacy boolean default false
) returns void language plpgsql security invoker set search_path = '' as $$
declare facilitator_name text;
begin
 if p_facilitator_id is not null then
  select concat_ws(' ',first_name,last_name) into facilitator_name from public.facilitators where id=p_facilitator_id;
  if not found then raise exception 'Facilitator not found.'; end if;
 elsif p_keep_legacy then
  select investment_facilitator into facilitator_name from public.investors where id=p_investor_id and facilitator_id is null;
 end if;
 perform public.update_investor_with_facilitator(p_investor_id,p_first_name,p_last_name,p_contact_numbers,p_inheritor_name,
  p_inheritor_contact_numbers,facilitator_name);
 update public.investors set facilitator_id=p_facilitator_id where id=p_investor_id;
end;
$$;
revoke all on function public.update_investor_with_registered_facilitator(uuid,text,text,text[],text,text[],uuid,boolean) from public,anon;
grant execute on function public.update_investor_with_registered_facilitator(uuid,text,text,text[],text,text[],uuid,boolean) to authenticated;

create function public.facilitator_investment_totals()
returns table(facilitator_id uuid, investor_count bigint, investment_brought numeric, withdrawn numeric, investment_balance numeric)
language sql security invoker set search_path = '' as $$
 select f.id, count(distinct i.id),
 coalesce(sum(t.amount) filter(where t.kind='deposit' and t.settlement_project_id is null),0),
 coalesce(sum(t.amount) filter(where t.kind='withdrawal' and t.settlement_project_id is null),0),
 coalesce(sum(case when t.kind='withdrawal' then -t.amount else t.amount end),0)
 from public.facilitators f left join public.investors i on i.facilitator_id=f.id
 left join public.investments t on t.investor_id=i.id group by f.id;
$$;
revoke all on function public.facilitator_investment_totals() from public,anon;
grant execute on function public.facilitator_investment_totals() to authenticated;

create table public.project_remuneration (
 project_id uuid primary key references public.projects(id) on delete restrict,
 investor_remuneration numeric(18,2) not null check (investor_remuneration >= 0),
 company_remuneration numeric(18,2) not null check (company_remuneration >= 0),
 completed_at timestamptz not null
);
alter table public.project_remuneration enable row level security;
revoke all on public.project_remuneration from public,anon,authenticated;
grant select on public.project_remuneration to authenticated;
create policy "Company users can read remuneration" on public.project_remuneration for select to authenticated using (true);

-- Match Profit & loss, including separate Muzarebah company remuneration.
-- Musharekah currently has no remuneration deduction configured.
create function private.project_remuneration_amounts(p_project_id uuid, p_result numeric)
returns table(investor_remuneration numeric, company_remuneration numeric)
language plpgsql security invoker set search_path = '' as $$
declare p public.projects; rates public.project_financial_settings; profit numeric;
 guarantee numeric; recorded numeric; tax numeric:=0; guarantee_profit numeric; investment_profit numeric:=0;
begin
 investor_remuneration:=0; company_remuneration:=0;
 select * into p from public.projects where id=p_project_id;
 if not found then raise exception 'Project not found.'; end if;
 if p_result <= 0 or p.project_base not in ('Murabeha','Muzarebah') then return next; return; end if;
 select * into rates from public.project_financial_settings where project_id=p_project_id;
 profit:=p_result;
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

create function private.record_completed_remuneration() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
 if old.investor_settlement is null and new.investor_settlement is not null then
  if auth.uid() is null then raise exception 'Sign in to complete a project.'; end if;
  insert into public.project_remuneration(project_id,investor_remuneration,company_remuneration,completed_at)
   select new.id,a.investor_remuneration,a.company_remuneration,(new.investor_settlement->>'posted_at')::timestamptz
   from private.project_remuneration_amounts(new.id,(new.investor_settlement->>'net_result')::numeric) a;
 end if;
 return new;
end;
$$;
revoke all on function private.record_completed_remuneration() from public,anon,authenticated;
create trigger record_completed_remuneration after update on public.projects
 for each row execute function private.record_completed_remuneration();

-- Existing settled projects have locked financial inputs: include their earned
-- remuneration without changing cash, investor postings, or completion history.
insert into public.project_remuneration(project_id,investor_remuneration,company_remuneration,completed_at)
 select p.id,a.investor_remuneration,a.company_remuneration,(p.investor_settlement->>'posted_at')::timestamptz
 from public.projects p cross join lateral private.project_remuneration_amounts(p.id,(p.investor_settlement->>'net_result')::numeric) a
 where p.investor_settlement is not null;
create function public.remuneration_balance() returns jsonb
language sql security invoker set search_path = '' as $$
 select jsonb_build_object('investor_remuneration',coalesce(sum(investor_remuneration),0),
  'company_remuneration',coalesce(sum(company_remuneration),0),
  'total',coalesce(sum(investor_remuneration+company_remuneration),0),'project_count',count(*))
 from public.project_remuneration;
$$;
revoke all on function public.remuneration_balance() from public,anon;
grant execute on function public.remuneration_balance() to authenticated;
