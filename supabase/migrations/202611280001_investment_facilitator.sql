-- Record the facilitator now; remuneration rates and payouts are configured separately later.
begin;
alter table public.investors add column investment_facilitator text;
grant insert (investment_facilitator), update (investment_facilitator) on public.investors to authenticated;

-- Reuse existing investor/contact/investment logic in the same transaction.
create function public.create_investor_with_facilitator(
  p_first_name text, p_last_name text, p_contact_numbers text[],
  p_inheritor_name text, p_inheritor_contact_numbers text[],
  p_amount numeric, p_investment_date date, p_note text,
  p_investment_facilitator text
) returns table (investor_id uuid, investment_id uuid)
language plpgsql security invoker set search_path = '' as $$
declare created record;
begin
  select * into created from public.create_investor_with_investment(
    p_first_name, p_last_name, p_contact_numbers, p_inheritor_name,
    p_inheritor_contact_numbers, p_amount, p_investment_date, p_note
  );
  update public.investors set investment_facilitator = nullif(trim(p_investment_facilitator), '')
    where id = created.investor_id;
  investor_id := created.investor_id;
  investment_id := created.investment_id;
  return next;
end;
$$;
revoke all on function public.create_investor_with_facilitator(text, text, text[], text, text[], numeric, date, text, text) from public, anon;
grant execute on function public.create_investor_with_facilitator(text, text, text[], text, text[], numeric, date, text, text) to authenticated;

create function public.update_investor_with_facilitator(
  p_investor_id uuid, p_first_name text, p_last_name text,
  p_contact_numbers text[], p_inheritor_name text, p_inheritor_contact_numbers text[],
  p_investment_facilitator text
) returns void language plpgsql security invoker set search_path = '' as $$
begin
  perform public.update_investor_details(p_investor_id, p_first_name, p_last_name,
    p_contact_numbers, p_inheritor_name, p_inheritor_contact_numbers);
  update public.investors set investment_facilitator = nullif(trim(p_investment_facilitator), '')
    where id = p_investor_id;
end;
$$;
revoke all on function public.update_investor_with_facilitator(uuid, text, text, text[], text, text[], text) from public, anon;
grant execute on function public.update_investor_with_facilitator(uuid, text, text, text[], text, text[], text) to authenticated;
commit;
