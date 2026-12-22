-- MeetBook security audit 2026-12-22: server-side rate limiting.
-- STATUS: NOT APPLIED. Prepared for review; apply only through the
-- existing apply-sql workflow (add a target) or the Supabase SQL editor,
-- then run the verification queries at the bottom.
--
-- Gap: auth endpoints are rate-limited by Supabase + Turnstile, and bot
-- writes are capped in the runner, but a signed-in human could insert
-- posts/messages directly via PostgREST with no frequency limit (RLS
-- pins authorship, not rate). Client maxlengths (post/message 2000)
-- are likewise unenforced server-side.
--
-- Design: BEFORE INSERT triggers, admins exempt (bot posts/messages
-- ride the admin identity and have their own caps). "createdAt" is
-- client-supplied epoch ms, so it is first clamped to server time when
-- it is implausible — otherwise backdating would dodge the window.
-- Limits are generous for a human on a phone: 20 posts/hour,
-- 180 messages/hour. Text caps are 2x the client maxlength so no
-- legitimate client flow can trip them.

create or replace function public.rate_limit_posts()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  now_ms bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint;
  recent integer;
begin
  if public.is_admin() then
    return new;
  end if;
  if length(coalesce(new.text, '')) > 4000 then
    raise exception 'post text too long' using errcode = '22001';
  end if;
  if new."createdAt" < now_ms - 300000 or new."createdAt" > now_ms + 300000 then
    new."createdAt" := now_ms;
  end if;
  select count(*) into recent
    from public.posts
   where "authorId" = new."authorId"
     and "createdAt" > now_ms - 3600000;
  if recent >= 20 then
    raise exception 'rate limit: too many posts, try again later'
      using errcode = '54000';
  end if;
  return new;
end;
$$;

create or replace function public.rate_limit_messages()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  now_ms bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint;
  recent integer;
begin
  if public.is_admin() then
    return new;
  end if;
  if length(coalesce(new.text, '')) > 4000 then
    raise exception 'message text too long' using errcode = '22001';
  end if;
  if new."createdAt" < now_ms - 300000 or new."createdAt" > now_ms + 300000 then
    new."createdAt" := now_ms;
  end if;
  select count(*) into recent
    from public.messages
   where "senderId" = new."senderId"
     and "createdAt" > now_ms - 3600000;
  if recent >= 180 then
    raise exception 'rate limit: too many messages, try again later'
      using errcode = '54000';
  end if;
  return new;
end;
$$;

revoke execute on function public.rate_limit_posts() from public, anon, authenticated;
revoke execute on function public.rate_limit_messages() from public, anon, authenticated;

drop trigger if exists posts_rate_limit on public.posts;
create trigger posts_rate_limit
  before insert on public.posts
  for each row execute function public.rate_limit_posts();

drop trigger if exists messages_rate_limit on public.messages;
create trigger messages_rate_limit
  before insert on public.messages
  for each row execute function public.rate_limit_messages();

-- Verification (run after applying):
--   select tgname from pg_trigger
--    where tgname in ('posts_rate_limit', 'messages_rate_limit')
--      and not tgisinternal;            -- expect 2 rows
-- Then, signed in as a normal user, insert 21 posts within an hour via
-- the app/API: the 21st must fail with 'rate limit: too many posts'.
-- Rollback:
--   drop trigger if exists posts_rate_limit on public.posts;
--   drop trigger if exists messages_rate_limit on public.messages;

-- Private-group self-join fix (audit 2026-12-22): join branch now
-- requires the group to be non-private; leave branch unchanged.
-- Approved private-group requests are added by the group owner/admin
-- through their own update policy, not by self-join.
drop policy if exists groups_update_self_membership on public.groups;
create policy groups_update_self_membership on public.groups
  for update to authenticated
  using (true)
  with check (
    name is not distinct from ((private."groups_row"(groups.id)).name)
    and description is not distinct from ((private."groups_row"(groups.id)).description)
    and privacy is not distinct from ((private."groups_row"(groups.id)).privacy)
    and cover is not distinct from ((private."groups_row"(groups.id)).cover)
    and "createdBy" is not distinct from ((private."groups_row"(groups.id))."createdBy")
    and "createdAt" is not distinct from ((private."groups_row"(groups.id))."createdAt")
    and (
      ( -- join: public groups only, add exactly the caller's uid
        ((private."groups_row"(groups.id)).privacy) <> 'private'
        and cardinality(members) = cardinality(((private."groups_row"(groups.id)).members)) + 1
        and members @> ((private."groups_row"(groups.id)).members)
        and (select auth.uid())::text = any (members)
        and not ((select auth.uid())::text = any (((private."groups_row"(groups.id)).members)))
      )
      or
      ( -- leave: remove exactly the caller's uid
        cardinality(members) = cardinality(((private."groups_row"(groups.id)).members)) - 1
        and ((private."groups_row"(groups.id)).members) @> members
        and ((select auth.uid())::text = any (((private."groups_row"(groups.id)).members)))
        and not ((select auth.uid())::text = any (members))
      )
    )
  );
