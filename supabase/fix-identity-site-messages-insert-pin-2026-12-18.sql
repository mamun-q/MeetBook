-- =====================================================================
-- Identity site — site_messages insert pin (2026-12-18, LOW / spam)
-- Project: ouyuijpxhhvtnxnvavza (shared MeetBook project)
-- Prepared by admin-authorization audit 2026-12-18. NOT APPLIED by the
-- audit; run in the Supabase SQL Editor after review. Idempotent.
--
-- Admin authorization itself PASSED the audit (site_content writes and
-- site_messages read/update/delete are public.is_admin()-gated; anon
-- has SELECT only on site_content). This file closes one adjacent
-- spam hole: site_messages_public_insert lets the caller choose
-- "createdAt" and "read", so a spammer could insert with a backdated
-- createdAt to bypass the site_messages_rate_limit trigger (which
-- counts rows with createdAt in the last hour) and read=true to hide
-- the message from the admin unread count.
-- Fix: a BEFORE INSERT trigger forces server time + read=false for
-- every non-admin insert. The contact form already sends exactly
-- those values, so no app change is needed. Trigger ordering vs the
-- rate-limit trigger: BEFORE triggers fire in name order, and
-- site_messages_insert_pin < site_messages_rate_limit, so the pin
-- runs first and the rate limiter then sees the true timestamp.
-- =====================================================================

create or replace function public.site_messages_insert_pin()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    new."createdAt" := (extract(epoch from now()) * 1000)::bigint;
    new."read" := false;
  end if;
  return new;
end;
$$;

drop trigger if exists site_messages_insert_pin on public.site_messages;
create trigger site_messages_insert_pin
  before insert on public.site_messages
  for each row execute function public.site_messages_insert_pin();

-- Verification (read-only): both triggers listed on site_messages.
select 'site-messages-pin-ok' as result;

select tgname
from pg_trigger t join pg_class c on c.oid = t.tgrelid
where c.relname = 'site_messages' and not t.tgisinternal
order by tgname;
