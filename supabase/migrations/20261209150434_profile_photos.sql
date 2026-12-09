-- Photos share the existing register access policies; R2 objects remain private.
alter table public.investors add column if not exists photo_r2_key text;
alter table public.muzaribs add column if not exists photo_r2_key text;
alter table public.partners add column if not exists photo_r2_key text;
grant update (photo_r2_key) on public.investors, public.muzaribs, public.partners to authenticated;
