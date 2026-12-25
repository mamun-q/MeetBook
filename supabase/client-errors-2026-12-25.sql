-- Client error tracking (production checklist #13, 2026-12-25).
-- Insert-only table: any visitor may report an error, nobody may read
-- rows back through the API (admin reads via Supabase dashboard /
-- service role). Length caps + RLS keep abuse surface tiny; the client
-- also dedupes and caps at 5 reports per session.
create table if not exists public.client_errors (
  id bigint generated always as identity primary key,
  message text not null check (char_length(message) <= 300),
  source text not null default 'error' check (char_length(source) <= 40),
  page text not null default '' check (char_length(page) <= 200),
  ua text not null default '' check (char_length(ua) <= 200),
  created_at timestamptz not null default now()
);
alter table public.client_errors enable row level security;
drop policy if exists client_errors_insert on public.client_errors;
create policy client_errors_insert on public.client_errors
  for insert to anon, authenticated with check (true);
-- No select/update/delete policies: API reads return nothing.
create index if not exists idx_client_errors_created
  on public.client_errors (created_at desc);
