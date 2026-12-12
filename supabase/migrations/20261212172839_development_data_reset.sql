-- Explicit development switch, inaccessible to browser clients. Disable this
-- before using real data: update private.development_reset_control set enabled=false;
create table private.development_reset_control (
 id boolean primary key default true check(id),
 enabled boolean not null default false
);
alter table private.development_reset_control enable row level security;
revoke all on private.development_reset_control from public,anon,authenticated;
-- This installation is currently used for development, as requested.
insert into private.development_reset_control(id,enabled) values(true,true);

-- Elevation is needed only here to truncate protected, completed financial
-- ledgers atomically. Keep their normal guards, grants and RLS untouched.
-- Like the rest of this shared staff app, this action is available to signed-in
-- staff while the server-side development switch is enabled.
create function public.reset_development_data(p_confirmation text) returns void
language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Sign in to reset development data.'; end if;
 if p_confirmation is distinct from 'ERASE ALL DATA' then
  raise exception 'Confirm erasing all system data before continuing.';
 end if;
 perform 1 from private.development_reset_control where id and enabled for share;
 if not found then raise exception 'Development data reset is disabled.'; end if;

 -- Explicit allowlist: no CASCADE, no auth/storage/migration tables, no
 -- trigger disabling or schema changes. Any unexpected dependency fails safely.
 truncate table
  public.projects,
  public.project_documents,
  public.project_expenses,
  public.project_expense_types,
  public.project_financial_settings,
  public.project_partners,
  public.project_installments,
  public.project_remuneration,
  public.remuneration_allocations,
  public.remuneration_withdrawals,
  public.remuneration_split_settings,
  public.investments,
  public.investor_contacts,
  public.investors,
  public.facilitators,
  public.partners,
  public.muzaribs,
  private.company_cash;

 insert into private.company_cash(id,balance) values(true,0);
 insert into public.remuneration_split_settings(id) values(true);
end;
$$;
revoke all on function public.reset_development_data(text) from public,anon;
grant execute on function public.reset_development_data(text) to authenticated;
