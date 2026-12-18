-- =====================================================================
-- fix-admin-authorization-2026-12-18.sql
-- STATUS: PREPARED 2026-12-18 from the admin-authorization audit.
--         NOT APPLIED. Do not paste into the dashboard until Limon
--         approves and the verification probes at the bottom can be
--         run with a normal (non-staff) test account + a moderator
--         test account immediately afterwards.
--
-- FINDINGS THIS FILE CLOSES (evidence: supabase/policies.sql +
-- schema.sql as of 2026-12-17, src/utils.js role ladder):
--
--  F1 (HIGH) The eleven SECURITY DEFINER row fetchers
--     public."users_row"/"messages_row"/"posts_row"/
--     "conversations_row"/… (policies.sql:105-191) are granted
--     EXECUTE to `authenticated` AND live in the PostgREST-exposed
--     `public` schema, so any signed-in user can call them directly
--     as RPCs — POST /rest/v1/rpc/messages_row {"p_id": …} — and read
--     ANY row by id, bypassing every SELECT policy: private DMs,
--     private posts, private-group member lists, and users.email
--     (undoing fix-user-email-exposure.sql). Anon is denied (live
--     probe 2026-12-18: 401), so this needs a normal account, which
--     registration currently allows anyone to create
--     (registration_open() = true, live probe).
--     FIX (section 1): move the fetchers to a `private` schema that
--     PostgREST does not expose, recreate the 17 policies that use
--     them (verbatim from policies.sql, only the schema prefix
--     changes; users_update_self_admin is recreated tightened in
--     section 3), then drop the public copies.
--     BEFORE APPLYING: confirm in Dashboard → Settings → API that
--     the exposed schemas are only `public` (+ `graphql_public`) —
--     `private` must NOT be listed.
--
--  F2 (HIGH) Plain `admin` can delete ANY user, including a
--     superadmin (users_delete_self_admin, policies.sql:603-605:
--     `id = auth.uid() or is_admin()`), although the app reserves
--     user deletion to superadmins and forbids managing a
--     superadmin at all (src/utils.js canManageUser/canChangeRole,
--     src/api.js adminDeleteUser superOnly). The same admin can
--     suspend/ban/unverify a superadmin and rewrite any user's
--     profile fields (users_update_self_admin, policies.sql:483-524
--     pins only role/isBot/status/verified/followers/botId/
--     createdAt/email). A superadmin can likewise demote/delete
--     another superadmin or change their own role
--     (users_update_superadmin, policies.sql:478-481, unpinned).
--     FIX (section 3): delete = self-while-active | admin deleting
--     a BOT profile | superadmin deleting a non-superadmin human;
--     admin-on-other updates move only status/verified (humans) or
--     name/username/avatar/bio (bot profiles, the ensureBotUserDoc
--     sync), never on a superadmin; the superadmin branch moves
--     only `role`, only on a non-superadmin human other than self,
--     only to an assignable role.
--
--  F3 (HIGH) users_insert_self (policies.sql:461-468) pins only
--     id/role/isBot/registration. A new account can insert its
--     profile with verified=true, a pre-filled followers list, a
--     fake email, status of its choice. Worse, a suspended/banned
--     or admin-deleted user still holds a Supabase Auth account:
--     delete the profile row (self-delete is allowed) and re-insert
--     it status='active', verified=true — ban and admin deletion
--     are both undone while registration is open.
--     FIX (section 3): pin status='active', verified=false,
--     "botId" null, empty followers/following/closeFriends, email =
--     the Auth JWT email, reserved usernames refused; self-delete
--     only while status='active'; a tombstone table records
--     non-active and admin/superadmin/SQL-editor deletions and the
--     insert policy refuses a tombstoned uid. (Restoring a deleted
--     user then needs a manual `delete from public."deletedUsers"`
--     in the SQL editor — deliberate.)
--     NOTE: the email pin assumes email/Google auth (the JWT always
--     carries `email`); if a future auth method has no email claim,
--     revisit this clause first.
--
--  F4 (MEDIUM, functionality) Moderators cannot actually delete
--     content server-side although the UI offers it
--     (src/api.js adminDeletePost/adminDeleteComment gate on
--     canModerate = moderator+): posts_delete and messages_delete
--     are author/admin and admin only (policies.sql:807-809,
--     1691-1693) and comments_delta_ok/replies_delta_ok only allow
--     the comment author or post author to remove. sbDelete does
--     not check affected rows, so the UI toasts success and writes
--     an audit entry while the post/message stays live.
--     FIX (section 4): moderator branch on both deletes + moderator
--     exception in the two comment-delta helpers.
--
--  F5 (MEDIUM) reports_insert (policies.sql:1928-1933) pins only
--     reporterId/status: a normal user can file a report that
--     already carries a forged `decision`/`appeal` (fake moderation
--     outcome in the victim's Support Inbox), and a banned user can
--     file reports (no writer_status_ok()).
--     FIX (section 5): decision must be null, appeal status 'none',
--     writer_status_ok(), targetType in the app's list, reason cap.
--     Residual (not fixed here): targetAuthorId/evidence are still
--     reporter-asserted; moderators must treat the snapshot as a
--     claim, not proof.
--
--  F6 (LOW) schema.sql's helpers (is_admin, is_superadmin,
--     is_moderator, caller_role, caller_user, writer_status_ok,
--     is_bot_user, registration_open) keep Postgres' default PUBLIC
--     execute: anon can call them as RPCs (live probe 2026-12-18:
--     200s; is_bot_user is a bot-oracle, registration_open leaks the
--     gate state). FIX (section 2): revoke from public/anon, grant
--     authenticated (every policy/RPC that calls them is
--     authenticated-only).
--
--  F7 (drift guard) policies.sql as committed would REOPEN two
--     applied fixes if re-run wholesale: its blanket grant
--     (policies.sql:81) restores table-level SELECT on users
--     (emails), and bot_settings_select is still `using (true)`
--     (policies.sql:2211-2213) although fix-user-email-exposure.sql
--     section 3 tightened it live. Section 6 re-asserts both, so
--     this file also serves as the re-apply safety net. Do not
--     re-run policies.sql / fix-rls-*.sql after this file without
--     re-running sections 1+6 (they recreate public."*_row").
--
-- NOT IN THIS FILE (needs an app patch first, see bottom):
--  bots_select `using (true)` exposes bots.personality (incl.
--  systemPrompt + companion album URLs), limits, model/provider to
--  every signed-in user, and fetchBots mirrors it to every client.
--  Closing it needs explicit-column reads + an admin RPC, exactly
--  like the users-email lockdown; a commented sketch is at the end.
--
-- Apply order: this whole file in one SQL-editor run (it is one
-- transaction), then the verification probes at the bottom.
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- 1. Move the *_row() SECURITY DEFINER fetchers out of the
--    PostgREST-exposed schema.
-- ---------------------------------------------------------------------
create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

create or replace function private."conversations_row"(p_id text)
returns public."conversations"
language sql security definer set search_path = public stable as $$
  select t from public."conversations" t where t.id = p_id
$$;
create or replace function private."events_row"(p_id text)
returns public."events"
language sql security definer set search_path = public stable as $$
  select t from public."events" t where t.id = p_id
$$;
create or replace function private."friendships_row"(p_id text)
returns public."friendships"
language sql security definer set search_path = public stable as $$
  select t from public."friendships" t where t.id = p_id
$$;
create or replace function private."groupRequests_row"(p_id text)
returns public."groupRequests"
language sql security definer set search_path = public stable as $$
  select t from public."groupRequests" t where t.id = p_id
$$;
create or replace function private."groups_row"(p_id text)
returns public."groups"
language sql security definer set search_path = public stable as $$
  select t from public."groups" t where t.id = p_id
$$;
create or replace function private."messages_row"(p_id text)
returns public."messages"
language sql security definer set search_path = public stable as $$
  select t from public."messages" t where t.id = p_id
$$;
create or replace function private."pages_row"(p_id text)
returns public."pages"
language sql security definer set search_path = public stable as $$
  select t from public."pages" t where t.id = p_id
$$;
create or replace function private."posts_row"(p_id text)
returns public."posts"
language sql security definer set search_path = public stable as $$
  select t from public."posts" t where t.id = p_id
$$;
create or replace function private."reviews_row"(p_id text)
returns public."reviews"
language sql security definer set search_path = public stable as $$
  select t from public."reviews" t where t.id = p_id
$$;
create or replace function private."stories_row"(p_id text)
returns public."stories"
language sql security definer set search_path = public stable as $$
  select t from public."stories" t where t.id = p_id
$$;
create or replace function private."users_row"(p_id text)
returns public."users"
language sql security definer set search_path = public stable as $$
  select t from public."users" t where t.id = p_id
$$;

revoke execute on function private."conversations_row"(text) from public, anon;
revoke execute on function private."events_row"(text) from public, anon;
revoke execute on function private."friendships_row"(text) from public, anon;
revoke execute on function private."groupRequests_row"(text) from public, anon;
revoke execute on function private."groups_row"(text) from public, anon;
revoke execute on function private."messages_row"(text) from public, anon;
revoke execute on function private."pages_row"(text) from public, anon;
revoke execute on function private."posts_row"(text) from public, anon;
revoke execute on function private."reviews_row"(text) from public, anon;
revoke execute on function private."stories_row"(text) from public, anon;
revoke execute on function private."users_row"(text) from public, anon;
-- Policy expressions evaluate as the caller, so `authenticated`
-- still needs EXECUTE — the protection is that PostgREST does not
-- expose the `private` schema as RPC endpoints at all.
grant execute on function private."conversations_row"(text) to authenticated;
grant execute on function private."events_row"(text) to authenticated;
grant execute on function private."friendships_row"(text) to authenticated;
grant execute on function private."groupRequests_row"(text) to authenticated;
grant execute on function private."groups_row"(text) to authenticated;
grant execute on function private."messages_row"(text) to authenticated;
grant execute on function private."pages_row"(text) to authenticated;
grant execute on function private."posts_row"(text) to authenticated;
grant execute on function private."reviews_row"(text) to authenticated;
grant execute on function private."stories_row"(text) to authenticated;
grant execute on function private."users_row"(text) to authenticated;

-- Recreate the 17 policies that referenced public."*_row"
-- (verbatim from policies.sql; only the schema prefix changed).
-- users_update_self_admin is recreated tightened in section 3.

drop policy if exists users_update_followers on public.users;
create policy users_update_followers on public.users
  for update to authenticated
  using (id <> (select auth.uid())::text)
  with check (
    name is not distinct from
      ((private."users_row"(users.id)).name)
    and username is not distinct from
      ((private."users_row"(users.id)).username)
    and email is not distinct from
      ((private."users_row"(users.id)).email)
    and bio is not distinct from
      ((private."users_row"(users.id)).bio)
    and avatar is not distinct from
      ((private."users_row"(users.id)).avatar)
    and cover is not distinct from
      ((private."users_row"(users.id)).cover)
    and work is not distinct from
      ((private."users_row"(users.id)).work)
    and education is not distinct from
      ((private."users_row"(users.id)).education)
    and "currentCity" is not distinct from
      ((private."users_row"(users.id))."currentCity")
    and hometown is not distinct from
      ((private."users_row"(users.id)).hometown)
    and relationship is not distinct from
      ((private."users_row"(users.id)).relationship)
    and website is not distinct from
      ((private."users_row"(users.id)).website)
    and nickname is not distinct from
      ((private."users_row"(users.id)).nickname)
    and dob is not distinct from
      ((private."users_row"(users.id)).dob)
    and gender is not distinct from
      ((private."users_row"(users.id)).gender)
    and role is not distinct from
      ((private."users_row"(users.id)).role)
    and "isBot" is not distinct from
      ((private."users_row"(users.id))."isBot")
    and "botId" is not distinct from
      ((private."users_row"(users.id))."botId")
    and status is not distinct from
      ((private."users_row"(users.id)).status)
    and verified is not distinct from
      ((private."users_row"(users.id)).verified)
    and online is not distinct from
      ((private."users_row"(users.id)).online)
    and "lastSeen" is not distinct from
      ((private."users_row"(users.id))."lastSeen")
    and "createdAt" is not distinct from
      ((private."users_row"(users.id))."createdAt")
    and following is not distinct from
      ((private."users_row"(users.id)).following)
    and "closeFriends" is not distinct from
      ((private."users_row"(users.id))."closeFriends")
    and settings is not distinct from
      ((private."users_row"(users.id)).settings)
    and (
      ( -- follow: append exactly the caller's uid
        jsonb_array_length(followers)
          = jsonb_array_length(((private."users_row"(users.id)).followers)) + 1
        and followers @> ((private."users_row"(users.id)).followers)
        and followers @> jsonb_build_array((select auth.uid())::text)
        and not (((private."users_row"(users.id)).followers)
                 @> jsonb_build_array((select auth.uid())::text))
      )
      or
      ( -- unfollow: remove exactly the caller's uid
        jsonb_array_length(followers)
          = jsonb_array_length(((private."users_row"(users.id)).followers)) - 1
        and ((private."users_row"(users.id)).followers) @> followers
        and ((private."users_row"(users.id)).followers)
              @> jsonb_build_array((select auth.uid())::text)
        and not (followers @> jsonb_build_array((select auth.uid())::text))
      )
    )
  );

drop policy if exists posts_update_author on public.posts;
create policy posts_update_author on public.posts
  for update to authenticated
  using ("authorId" = (select auth.uid())::text)
  with check (
    "authorId" = (select auth.uid())::text
    and image is not distinct from
      ((private."posts_row"(posts.id)).image)
    and visibility is not distinct from
      ((private."posts_row"(posts.id)).visibility)
    and "audienceIds" is not distinct from
      ((private."posts_row"(posts.id))."audienceIds")
    and "createdAt" is not distinct from
      ((private."posts_row"(posts.id))."createdAt")
    and likes is not distinct from
      ((private."posts_row"(posts.id)).likes)
    and reactions is not distinct from
      ((private."posts_row"(posts.id)).reactions)
    and comments is not distinct from
      ((private."posts_row"(posts.id)).comments)
    and shares is not distinct from
      ((private."posts_row"(posts.id)).shares)
    and "sharedFrom" is not distinct from
      ((private."posts_row"(posts.id))."sharedFrom")
    and "savedBy" is not distinct from
      ((private."posts_row"(posts.id))."savedBy")
    and "groupId" is not distinct from
      ((private."posts_row"(posts.id))."groupId")
    and "pageId" is not distinct from
      ((private."posts_row"(posts.id))."pageId")
    and "pageName" is not distinct from
      ((private."posts_row"(posts.id))."pageName")
    and "pageAvatar" is not distinct from
      ((private."posts_row"(posts.id))."pageAvatar")
    and poll is not distinct from
      ((private."posts_row"(posts.id)).poll)
    and location is not distinct from
      ((private."posts_row"(posts.id)).location)
    and feeling is not distinct from
      ((private."posts_row"(posts.id)).feeling)
    and pinned is not distinct from
      ((private."posts_row"(posts.id)).pinned)
  );

drop policy if exists posts_update_engagement on public.posts;
create policy posts_update_engagement on public.posts
  for update to authenticated
  using (true)
  with check (
    "authorId" is not distinct from
      ((private."posts_row"(posts.id))."authorId")
    and text is not distinct from
      ((private."posts_row"(posts.id)).text)
    and image is not distinct from
      ((private."posts_row"(posts.id)).image)
    and visibility is not distinct from
      ((private."posts_row"(posts.id)).visibility)
    and "groupId" is not distinct from
      ((private."posts_row"(posts.id))."groupId")
    and "pageId" is not distinct from
      ((private."posts_row"(posts.id))."pageId")
    and "audienceIds" is not distinct from
      ((private."posts_row"(posts.id))."audienceIds")
    and "pageName" is not distinct from
      ((private."posts_row"(posts.id))."pageName")
    and "pageAvatar" is not distinct from
      ((private."posts_row"(posts.id))."pageAvatar")
    and "sharedFrom" is not distinct from
      ((private."posts_row"(posts.id))."sharedFrom")
    and location is not distinct from
      ((private."posts_row"(posts.id)).location)
    and feeling is not distinct from
      ((private."posts_row"(posts.id)).feeling)
    and "createdAt" is not distinct from
      ((private."posts_row"(posts.id))."createdAt")
    and "editedAt" is not distinct from
      ((private."posts_row"(posts.id))."editedAt")
    and public.uid_list_delta_ok(
          ((private."posts_row"(posts.id)).likes), likes,
          (select auth.uid())::text)
    and public.uid_list_delta_ok(
          ((private."posts_row"(posts.id))."savedBy"), "savedBy",
          (select auth.uid())::text)
    and public.uid_map_delta_ok(
          ((private."posts_row"(posts.id)).reactions), reactions,
          (select auth.uid())::text)
    and public.post_poll_delta_ok(
          ((private."posts_row"(posts.id)).poll), poll,
          (select auth.uid())::text)
    and (
      shares = ((private."posts_row"(posts.id)).shares)
      or shares = ((private."posts_row"(posts.id)).shares) + 1
    )
    and (
      pinned is not distinct from
        ((private."posts_row"(posts.id)).pinned)
      or exists (
        select 1 from public.groups g
        where g.id = ((private."posts_row"(posts.id))."groupId")
          and g."createdBy" = (select auth.uid())::text
      )
    )
    and public.comments_delta_ok(
          ((private."posts_row"(posts.id)).comments), comments,
          (select auth.uid())::text,
          ((private."posts_row"(posts.id))."authorId"))
  );

drop policy if exists stories_update_author_admin on public.stories;
create policy stories_update_author_admin on public.stories
  for update to authenticated
  using ("authorId" = (select auth.uid())::text or public.is_admin())
  with check (
    ("authorId" = (select auth.uid())::text or public.is_admin())
    and "authorId" is not distinct from
      ((private."stories_row"(stories.id))."authorId")
    and image is not distinct from
      ((private."stories_row"(stories.id)).image)
    and text is not distinct from
      ((private."stories_row"(stories.id)).text)
    and bg is not distinct from
      ((private."stories_row"(stories.id)).bg)
    and visibility is not distinct from
      ((private."stories_row"(stories.id)).visibility)
    and "audienceIds" is not distinct from
      ((private."stories_row"(stories.id))."audienceIds")
    and views is not distinct from
      ((private."stories_row"(stories.id)).views)
    and "createdAt" is not distinct from
      ((private."stories_row"(stories.id))."createdAt")
  );

drop policy if exists stories_update_views on public.stories;
create policy stories_update_views on public.stories
  for update to authenticated
  using (true)
  with check (
    "authorId" is not distinct from
      ((private."stories_row"(stories.id))."authorId")
    and image is not distinct from
      ((private."stories_row"(stories.id)).image)
    and text is not distinct from
      ((private."stories_row"(stories.id)).text)
    and bg is not distinct from
      ((private."stories_row"(stories.id)).bg)
    and visibility is not distinct from
      ((private."stories_row"(stories.id)).visibility)
    and "audienceIds" is not distinct from
      ((private."stories_row"(stories.id))."audienceIds")
    and "createdAt" is not distinct from
      ((private."stories_row"(stories.id))."createdAt")
    and jsonb_array_length(views)
          = jsonb_array_length(((private."stories_row"(stories.id)).views)) + 1
    and views @> ((private."stories_row"(stories.id)).views)
    and views @> jsonb_build_array((select auth.uid())::text)
    and not (((private."stories_row"(stories.id)).views)
             @> jsonb_build_array((select auth.uid())::text))
  );

drop policy if exists groups_update_admin_creator on public.groups;
create policy groups_update_admin_creator on public.groups
  for update to authenticated
  using (public.is_admin() or "createdBy" = (select auth.uid())::text)
  with check (
    (public.is_admin() or "createdBy" = (select auth.uid())::text)
    and "createdBy" is not distinct from
      ((private."groups_row"(groups.id))."createdBy")
    and "createdAt" is not distinct from
      ((private."groups_row"(groups.id))."createdAt")
    and (
      public.is_admin()
      or members is not distinct from
        ((private."groups_row"(groups.id)).members)
      or (
        cardinality(members)
          = cardinality(((private."groups_row"(groups.id)).members)) + 1
        and members @> ((private."groups_row"(groups.id)).members)
      )
      or (
        cardinality(members)
          = cardinality(((private."groups_row"(groups.id)).members)) - 1
        and ((private."groups_row"(groups.id)).members) @> members
        and not exists (
          select 1
          from unnest(((private."groups_row"(groups.id)).members)) x
          where x <> all (members)
            and x = ((private."groups_row"(groups.id))."createdBy"))
      )
    )
  );

drop policy if exists groups_update_self_membership on public.groups;
create policy groups_update_self_membership on public.groups
  for update to authenticated
  using (true)
  with check (
    name is not distinct from
      ((private."groups_row"(groups.id)).name)
    and description is not distinct from
      ((private."groups_row"(groups.id)).description)
    and privacy is not distinct from
      ((private."groups_row"(groups.id)).privacy)
    and cover is not distinct from
      ((private."groups_row"(groups.id)).cover)
    and "createdBy" is not distinct from
      ((private."groups_row"(groups.id))."createdBy")
    and "createdAt" is not distinct from
      ((private."groups_row"(groups.id))."createdAt")
    and (
      ( -- join: add exactly the caller's uid
        cardinality(members)
          = cardinality(((private."groups_row"(groups.id)).members)) + 1
        and members @> ((private."groups_row"(groups.id)).members)
        and (select auth.uid())::text = any (members)
        and not ((select auth.uid())::text = any (((private."groups_row"(groups.id)).members)))
      )
      or
      ( -- leave: remove exactly the caller's uid
        cardinality(members)
          = cardinality(((private."groups_row"(groups.id)).members)) - 1
        and ((private."groups_row"(groups.id)).members) @> members
        and ((select auth.uid())::text = any (((private."groups_row"(groups.id)).members)))
        and not ((select auth.uid())::text = any (members))
      )
    )
  );

drop policy if exists group_requests_update on public."groupRequests";
create policy group_requests_update on public."groupRequests"
  for update to authenticated
  using ("groupOwnerId" = (select auth.uid())::text or public.is_admin())
  with check (
    ("groupOwnerId" = (select auth.uid())::text or public.is_admin())
    and "userId" is not distinct from
      ((private."groupRequests_row"("groupRequests".id))."userId")
    and "groupId" is not distinct from
      ((private."groupRequests_row"("groupRequests".id))."groupId")
    and "groupOwnerId" is not distinct from
      ((private."groupRequests_row"("groupRequests".id))."groupOwnerId")
  );

drop policy if exists pages_update_followers on public.pages;
create policy pages_update_followers on public.pages
  for update to authenticated
  using (true)
  with check (
    name is not distinct from
      ((private."pages_row"(pages.id)).name)
    and category is not distinct from
      ((private."pages_row"(pages.id)).category)
    and about is not distinct from
      ((private."pages_row"(pages.id)).about)
    and avatar is not distinct from
      ((private."pages_row"(pages.id)).avatar)
    and cover is not distinct from
      ((private."pages_row"(pages.id)).cover)
    and "ownerId" is not distinct from
      ((private."pages_row"(pages.id))."ownerId")
    and "createdAt" is not distinct from
      ((private."pages_row"(pages.id))."createdAt")
    and (
      ( -- follow: append exactly the caller's uid
        jsonb_array_length(followers)
          = jsonb_array_length(((private."pages_row"(pages.id)).followers)) + 1
        and followers @> ((private."pages_row"(pages.id)).followers)
        and followers @> jsonb_build_array((select auth.uid())::text)
        and not (((private."pages_row"(pages.id)).followers)
                 @> jsonb_build_array((select auth.uid())::text))
      )
      or
      ( -- unfollow: remove exactly the caller's uid
        jsonb_array_length(followers)
          = jsonb_array_length(((private."pages_row"(pages.id)).followers)) - 1
        and ((private."pages_row"(pages.id)).followers) @> followers
        and ((private."pages_row"(pages.id)).followers)
              @> jsonb_build_array((select auth.uid())::text)
        and not (followers @> jsonb_build_array((select auth.uid())::text))
      )
    )
  );

drop policy if exists reviews_update on public.reviews;
create policy reviews_update on public.reviews
  for update to authenticated
  using ("authorId" = (select auth.uid())::text or public.is_admin())
  with check (
    "authorId" is not distinct from
      ((private."reviews_row"(reviews.id))."authorId")
    and "pageId" is not distinct from
      ((private."reviews_row"(reviews.id))."pageId")
    and rating between 1 and 5
  );

drop policy if exists events_update_admin_creator on public.events;
create policy events_update_admin_creator on public.events
  for update to authenticated
  using (public.is_admin() or "createdBy" = (select auth.uid())::text)
  with check (
    (public.is_admin() or "createdBy" = (select auth.uid())::text)
    and "createdBy" is not distinct from
      ((private."events_row"(events.id))."createdBy")
    and "createdAt" is not distinct from
      ((private."events_row"(events.id))."createdAt")
  );

drop policy if exists events_update_rsvp on public.events;
create policy events_update_rsvp on public.events
  for update to authenticated
  using (true)
  with check (
    "createdBy" is not distinct from
      ((private."events_row"(events.id))."createdBy")
    and title is not distinct from
      ((private."events_row"(events.id)).title)
    and description is not distinct from
      ((private."events_row"(events.id)).description)
    and "dateTime" is not distinct from
      ((private."events_row"(events.id))."dateTime")
    and location is not distinct from
      ((private."events_row"(events.id)).location)
    and cover is not distinct from
      ((private."events_row"(events.id)).cover)
    and visibility is not distinct from
      ((private."events_row"(events.id)).visibility)
    and "audienceIds" is not distinct from
      ((private."events_row"(events.id))."audienceIds")
    and "createdAt" is not distinct from
      ((private."events_row"(events.id))."createdAt")
    and public.uid_list_delta_ok(
          ((private."events_row"(events.id)).going), going,
          (select auth.uid())::text)
    and public.uid_list_delta_ok(
          ((private."events_row"(events.id)).interested), interested,
          (select auth.uid())::text)
    and not (
      going @> jsonb_build_array((select auth.uid())::text)
      and interested @> jsonb_build_array((select auth.uid())::text)
      and not (
        ((private."events_row"(events.id)).going)
          @> jsonb_build_array((select auth.uid())::text)
        and ((private."events_row"(events.id)).interested)
          @> jsonb_build_array((select auth.uid())::text)
      )
    )
  );

drop policy if exists conversations_update_participant on public.conversations;
create policy conversations_update_participant on public.conversations
  for update to authenticated
  using ((select auth.uid())::text = any (participants))
  with check (
    "isGroup" is not distinct from
      ((private."conversations_row"(conversations.id))."isGroup")
    and "createdBy" is not distinct from
      ((private."conversations_row"(conversations.id))."createdBy")
    and "createdAt" is not distinct from
      ((private."conversations_row"(conversations.id))."createdAt")
    and typing is not distinct from
      ((private."conversations_row"(conversations.id)).typing)
    and (
      participants is not distinct from
        ((private."conversations_row"(conversations.id)).participants)
      or (
        ((private."conversations_row"(conversations.id))."isGroup")
        and participants
              @> ((private."conversations_row"(conversations.id)).participants)
        and cardinality(participants)
              > cardinality(((private."conversations_row"(conversations.id)).participants))
      )
      or (
        ((private."conversations_row"(conversations.id))."isGroup")
        and cardinality(participants)
              = cardinality(((private."conversations_row"(conversations.id)).participants)) - 1
        and ((private."conversations_row"(conversations.id)).participants)
              @> participants
        and cardinality(participants) >= 2
        and exists (
          select 1
          from unnest(((private."conversations_row"(conversations.id)).participants)) x
          where x <> all (participants)
            and (
              x = (select auth.uid())::text
              or ((private."conversations_row"(conversations.id))."createdBy")
                   = (select auth.uid())::text
              or public.is_admin()
            ))
      )
    )
    and public.uid_list_delta_ok(
          ((private."conversations_row"(conversations.id))."archivedBy"),
          "archivedBy", (select auth.uid())::text)
    and public.uid_list_delta_ok(
          ((private."conversations_row"(conversations.id))."mutedBy"),
          "mutedBy", (select auth.uid())::text)
    and public.uid_list_delta_ok(
          ((private."conversations_row"(conversations.id))."pinnedBy"),
          "pinnedBy", (select auth.uid())::text)
    and public.jsonb_list_without_uid(
          ((private."conversations_row"(conversations.id))."acceptedBy"),
          (select auth.uid())::text)
          = public.jsonb_list_without_uid(
              "acceptedBy", (select auth.uid())::text)
    and public.jsonb_uid_count(
          "acceptedBy", (select auth.uid())::text)
          >= public.jsonb_uid_count(
               ((private."conversations_row"(conversations.id))."acceptedBy"),
               (select auth.uid())::text)
    and ("mutedUntil" - (select auth.uid())::text)
          = (((private."conversations_row"(conversations.id))."mutedUntil")
             - (select auth.uid())::text)
    and (
      "joinCode" is not distinct from
        ((private."conversations_row"(conversations.id))."joinCode")
      or (
        ((private."conversations_row"(conversations.id))."joinCode") = ''
        and "joinCode" <> ''
      )
    )
  );

drop policy if exists conversations_update_self_join on public.conversations;
create policy conversations_update_self_join on public.conversations
  for update to authenticated
  using (not ((select auth.uid())::text = any (participants)))
  with check (
    (select auth.uid())::text = any (participants)
    and cardinality(participants)
          = cardinality(((private."conversations_row"(conversations.id)).participants)) + 1
    and participants @> ((private."conversations_row"(conversations.id)).participants)
    and "isGroup" is not distinct from
      ((private."conversations_row"(conversations.id))."isGroup")
    and title is not distinct from
      ((private."conversations_row"(conversations.id)).title)
    and "createdBy" is not distinct from
      ((private."conversations_row"(conversations.id))."createdBy")
    and "createdAt" is not distinct from
      ((private."conversations_row"(conversations.id))."createdAt")
    and typing is not distinct from
      ((private."conversations_row"(conversations.id)).typing)
    and theme is not distinct from
      ((private."conversations_row"(conversations.id)).theme)
    and emoji is not distinct from
      ((private."conversations_row"(conversations.id)).emoji)
    and nicknames is not distinct from
      ((private."conversations_row"(conversations.id)).nicknames)
    and "archivedBy" is not distinct from
      ((private."conversations_row"(conversations.id))."archivedBy")
    and "mutedBy" is not distinct from
      ((private."conversations_row"(conversations.id))."mutedBy")
    and "pinnedBy" is not distinct from
      ((private."conversations_row"(conversations.id))."pinnedBy")
    and "acceptedBy" is not distinct from
      ((private."conversations_row"(conversations.id))."acceptedBy")
    and "mutedUntil" is not distinct from
      ((private."conversations_row"(conversations.id))."mutedUntil")
    and vanish is not distinct from
      ((private."conversations_row"(conversations.id)).vanish)
    and "joinCode" is not distinct from
      ((private."conversations_row"(conversations.id))."joinCode")
    and ((private."conversations_row"(conversations.id))."joinCode") <> ''
    and exists (
      select 1 from public.invites i
      where i.id = ((private."conversations_row"(conversations.id))."joinCode")
    )
  );

drop policy if exists invites_select on public.invites;
create policy invites_select on public.invites
  for select to authenticated
  using (
    "createdBy" = (select auth.uid())::text
    or public.is_admin()
    or ((private."conversations_row"("conversationId"))."createdBy")
         = (select auth.uid())::text
  );

drop policy if exists messages_update on public.messages;
create policy messages_update on public.messages
  for update to authenticated
  using ((select auth.uid())::text = any (participants))
  with check (
    "senderId" is not distinct from
      ((private."messages_row"(messages.id))."senderId")
    and "conversationId" is not distinct from
      ((private."messages_row"(messages.id))."conversationId")
    and participants is not distinct from
      ((private."messages_row"(messages.id)).participants)
    and "createdAt" is not distinct from
      ((private."messages_row"(messages.id))."createdAt")
    and sticker is not distinct from
      ((private."messages_row"(messages.id)).sticker)
    and location is not distinct from
      ((private."messages_row"(messages.id)).location)
    and file is not distinct from
      ((private."messages_row"(messages.id)).file)
    and mentions is not distinct from
      ((private."messages_row"(messages.id)).mentions)
    and "replyToId" is not distinct from
      ((private."messages_row"(messages.id))."replyToId")
    and "replyToName" is not distinct from
      ((private."messages_row"(messages.id))."replyToName")
    and "replyToText" is not distinct from
      ((private."messages_row"(messages.id))."replyToText")
    and forwarded is not distinct from
      ((private."messages_row"(messages.id)).forwarded)
    and vanish is not distinct from
      ((private."messages_row"(messages.id)).vanish)
    and "expiresAt" is not distinct from
      ((private."messages_row"(messages.id))."expiresAt")
    -- text/editedAt: only the sender edits (editMessage)
    and (
      text is not distinct from
        ((private."messages_row"(messages.id)).text)
      or (select auth.uid())::text
           = ((private."messages_row"(messages.id))."senderId")
    )
    and (
      "editedAt" is not distinct from
        ((private."messages_row"(messages.id))."editedAt")
      or (select auth.uid())::text
           = ((private."messages_row"(messages.id))."senderId")
    )
    -- unsent: only the sender, only false -> true (unsendMessage)
    and (
      unsent is not distinct from
        ((private."messages_row"(messages.id)).unsent)
      or (
        (select auth.uid())::text
          = ((private."messages_row"(messages.id))."senderId")
        and unsent
        and not ((private."messages_row"(messages.id)).unsent)
      )
    )
    -- image/audio: only cleared, by the sender, as part of unsend
    and (
      image is not distinct from
        ((private."messages_row"(messages.id)).image)
      or (
        (select auth.uid())::text
          = ((private."messages_row"(messages.id))."senderId")
        and unsent
        and not ((private."messages_row"(messages.id)).unsent)
        and image = ''
      )
    )
    and (
      audio is not distinct from
        ((private."messages_row"(messages.id)).audio)
      or (
        (select auth.uid())::text
          = ((private."messages_row"(messages.id))."senderId")
        and unsent
        and not ((private."messages_row"(messages.id)).unsent)
        and audio = ''
      )
    )
    -- status/readBy: read receipts only — status may become
    -- 'read', readBy may only gain the caller's own uid
    -- (markConversationRead)
    and (
      status is not distinct from
        ((private."messages_row"(messages.id)).status)
      or status = 'read'
    )
    and public.uid_list_add_ok(
          ((private."messages_row"(messages.id))."readBy"), "readBy",
          (select auth.uid())::text)
    -- reactions: only the caller's own reactions move
    -- (toggleMessageReaction); the sender's unsend may clear all
    and (
      public.msg_reactions_delta_ok(
        ((private."messages_row"(messages.id)).reactions), reactions,
        (select auth.uid())::text)
      or (
        (select auth.uid())::text
          = ((private."messages_row"(messages.id))."senderId")
        and unsent
        and not ((private."messages_row"(messages.id)).unsent)
        and reactions = '{}'::jsonb
      )
    )
    -- pin trio: unchanged, or a pin stamped with the caller, or an
    -- unpin reset (togglePinMessage — any participant may pin)
    and (
      (
        pinned is not distinct from
          ((private."messages_row"(messages.id)).pinned)
        and "pinnedBy" is not distinct from
          ((private."messages_row"(messages.id))."pinnedBy")
        and "pinnedAt" is not distinct from
          ((private."messages_row"(messages.id))."pinnedAt")
      )
      or (
        pinned
        and "pinnedBy" = (select auth.uid())::text
      )
      or (
        not pinned
        and "pinnedBy" = ''
        and "pinnedAt" = 0
      )
    )
    -- hiddenFor: only gains the caller's own uid (hideMessage)
    and public.uid_list_add_ok(
          ((private."messages_row"(messages.id))."hiddenFor"), "hiddenFor",
          (select auth.uid())::text)
    -- chat poll: votes move only at the caller's own uid
    -- (voteChatPoll)
    and public.chat_poll_delta_ok(
          ((private."messages_row"(messages.id)).poll), poll,
          (select auth.uid())::text)
  );

drop policy if exists friendships_update_recipient_accept on public.friendships;
create policy friendships_update_recipient_accept on public.friendships
  for update to authenticated
  using (
    "to" = (select auth.uid())::text
    and status = 'pending'
  )
  with check (
    status = 'accepted'
    and "from" is not distinct from
      ((private."friendships_row"(friendships.id))."from")
    and "to" is not distinct from
      ((private."friendships_row"(friendships.id))."to")
    and "createdAt" is not distinct from
      ((private."friendships_row"(friendships.id))."createdAt")
  );

-- ---------------------------------------------------------------------
-- 2. Helper functions: authenticated-only execute (F6).
-- ---------------------------------------------------------------------
revoke execute on function public.caller_user() from public, anon;
revoke execute on function public.caller_role() from public, anon;
revoke execute on function public.is_admin() from public, anon;
revoke execute on function public.is_superadmin() from public, anon;
revoke execute on function public.is_moderator() from public, anon;
revoke execute on function public.writer_status_ok() from public, anon;
revoke execute on function public.is_bot_user(text) from public, anon;
revoke execute on function public.registration_open() from public, anon;
grant execute on function public.caller_user() to authenticated;
grant execute on function public.caller_role() to authenticated;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.is_superadmin() to authenticated;
grant execute on function public.is_moderator() to authenticated;
grant execute on function public.writer_status_ok() to authenticated;
grant execute on function public.is_bot_user(text) to authenticated;
grant execute on function public.registration_open() to authenticated;

-- ---------------------------------------------------------------------
-- 3. users: insert pins + tombstone, delete ladder, update ladder
--    (F2 + F3).
-- ---------------------------------------------------------------------

-- Tombstones for deleted accounts that must not resurrect under the
-- same Auth uid. No client policies at all: RLS deny-all, and no
-- grants — only the trigger (SECURITY DEFINER) and the SQL editor
-- touch it.
create table if not exists public."deletedUsers" (
  id          text primary key,   -- the deleted users.id (= auth uid)
  reason      text not null default '',
  "createdAt" bigint not null default 0
);
alter table public."deletedUsers" enable row level security;
revoke all on public."deletedUsers" from public, anon, authenticated;

create or replace function private.caller_tombstoned()
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from public."deletedUsers" d
    where d.id = (select auth.uid())::text
  )
$$;
revoke execute on function private.caller_tombstoned() from public, anon;
grant execute on function private.caller_tombstoned() to authenticated;

create or replace function private.tombstone_deleted_user()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  -- Bot profiles never resurrect through registration (they have no
  -- Auth account); an active user deleting THEMSELVES may return.
  -- Everything else — suspended/banned rows however deleted, and
  -- any deletion by someone else (admin/superadmin/SQL editor,
  -- where auth.uid() is another uid or null) — is tombstoned.
  if not old."isBot"
     and (coalesce(old.status, 'active') <> 'active'
          or (select auth.uid())::text is distinct from old.id) then
    insert into public."deletedUsers" (id, reason, "createdAt")
    values (old.id,
            case when coalesce(old.status, 'active') <> 'active'
                 then 'deleted while ' || old.status
                 else 'deleted by admin' end,
            (extract(epoch from clock_timestamp()) * 1000)::bigint)
    on conflict (id) do nothing;
  end if;
  return old;
end;
$$;
revoke execute on function private.tombstone_deleted_user() from public, anon;
grant execute on function private.tombstone_deleted_user() to authenticated;

drop trigger if exists users_tombstone_on_delete on public.users;
create trigger users_tombstone_on_delete
  before delete on public.users
  for each row execute function private.tombstone_deleted_user();

-- Self-registration: a fresh profile is a plain, unverified, active
-- user with no social graph and the Auth account's own email.
drop policy if exists users_insert_self on public.users;
create policy users_insert_self on public.users
  for insert to authenticated
  with check (
    id = (select auth.uid())::text
    and role = 'user'
    and not "isBot"
    and status = 'active'
    and not verified
    and "botId" is null
    and followers = '[]'::jsonb
    and following = '[]'::jsonb
    and "closeFriends" = '[]'::jsonb
    and lower(email) = lower(coalesce((select auth.jwt()) ->> 'email', ''))
    and username = lower(username)
    and username not in ('admin', 'meetbook', 'support', 'system', 'moderator')
    and public.registration_open()
    and not private.caller_tombstoned()
  );

-- Admin-created bot profiles: same shape the app writes
-- (botUserProfile), nothing extra.
drop policy if exists users_insert_admin_bot on public.users;
create policy users_insert_admin_bot on public.users
  for insert to authenticated
  with check (
    public.is_admin()
    and "isBot"
    and role = 'bot'
    and status = 'active'
    and not verified
    and "botId" = id
  );

-- Superadmin branch: role changes only, on a non-superadmin human
-- other than yourself, to an assignable role. Every other column
-- is pinned; status/verified ride the admin branch below, profile
-- fields are the owner's own.
drop policy if exists users_update_superadmin on public.users;
create policy users_update_superadmin on public.users
  for update to authenticated
  using (
    public.is_superadmin()
    and id <> (select auth.uid())::text
    and role <> 'superadmin'
    and not "isBot"
  )
  with check (
    public.is_superadmin()
    and id <> (select auth.uid())::text
    and (private."users_row"(users.id)).role <> 'superadmin'
    and not (private."users_row"(users.id))."isBot"
    and role in ('user', 'analyst', 'moderator', 'admin', 'superadmin')
    and "isBot" is not distinct from (private."users_row"(users.id))."isBot"
    and name is not distinct from (private."users_row"(users.id)).name
    and username is not distinct from (private."users_row"(users.id)).username
    and email is not distinct from (private."users_row"(users.id)).email
    and bio is not distinct from (private."users_row"(users.id)).bio
    and avatar is not distinct from (private."users_row"(users.id)).avatar
    and cover is not distinct from (private."users_row"(users.id)).cover
    and work is not distinct from (private."users_row"(users.id)).work
    and education is not distinct from (private."users_row"(users.id)).education
    and "currentCity" is not distinct from (private."users_row"(users.id))."currentCity"
    and hometown is not distinct from (private."users_row"(users.id)).hometown
    and relationship is not distinct from (private."users_row"(users.id)).relationship
    and website is not distinct from (private."users_row"(users.id)).website
    and nickname is not distinct from (private."users_row"(users.id)).nickname
    and dob is not distinct from (private."users_row"(users.id)).dob
    and gender is not distinct from (private."users_row"(users.id)).gender
    and "botId" is not distinct from (private."users_row"(users.id))."botId"
    and status is not distinct from (private."users_row"(users.id)).status
    and verified is not distinct from (private."users_row"(users.id)).verified
    and online is not distinct from (private."users_row"(users.id)).online
    and "lastSeen" is not distinct from (private."users_row"(users.id))."lastSeen"
    and "createdAt" is not distinct from (private."users_row"(users.id))."createdAt"
    and followers is not distinct from (private."users_row"(users.id)).followers
    and following is not distinct from (private."users_row"(users.id)).following
    and "closeFriends" is not distinct from (private."users_row"(users.id))."closeFriends"
    and settings is not distinct from (private."users_row"(users.id)).settings
  );

-- Self / admin branch:
--  * self: profile fields free; role/isBot/status/verified/
--    followers/botId/createdAt/email pinned (as before).
--  * admin on a human other (never a superadmin): ONLY
--    status/verified move (adminSetUserStatus/adminSetVerified).
--  * admin on a bot profile: ONLY name/username/avatar/bio move
--    (ensureBotUserDoc identity sync).
drop policy if exists users_update_self_admin on public.users;
create policy users_update_self_admin on public.users
  for update to authenticated
  using (id = (select auth.uid())::text or public.is_admin())
  with check (
    role is not distinct from (private."users_row"(users.id)).role
    and "isBot" is not distinct from (private."users_row"(users.id))."isBot"
    and followers is not distinct from (private."users_row"(users.id)).followers
    and "botId" is not distinct from (private."users_row"(users.id))."botId"
    and "createdAt" is not distinct from (private."users_row"(users.id))."createdAt"
    and email is not distinct from (private."users_row"(users.id)).email
    and (
      -- self
      id = (select auth.uid())::text
      and status is not distinct from (private."users_row"(users.id)).status
      and verified is not distinct from (private."users_row"(users.id)).verified
      or
      -- admin managing a human (status/verified only)
      (public.is_admin()
       and id <> (select auth.uid())::text
       and not (private."users_row"(users.id))."isBot"
       and (private."users_row"(users.id)).role <> 'superadmin'
       and name is not distinct from (private."users_row"(users.id)).name
       and username is not distinct from (private."users_row"(users.id)).username
       and bio is not distinct from (private."users_row"(users.id)).bio
       and avatar is not distinct from (private."users_row"(users.id)).avatar
       and cover is not distinct from (private."users_row"(users.id)).cover
       and work is not distinct from (private."users_row"(users.id)).work
       and education is not distinct from (private."users_row"(users.id)).education
       and "currentCity" is not distinct from (private."users_row"(users.id))."currentCity"
       and hometown is not distinct from (private."users_row"(users.id)).hometown
       and relationship is not distinct from (private."users_row"(users.id)).relationship
       and website is not distinct from (private."users_row"(users.id)).website
       and nickname is not distinct from (private."users_row"(users.id)).nickname
       and dob is not distinct from (private."users_row"(users.id)).dob
       and gender is not distinct from (private."users_row"(users.id)).gender
       and online is not distinct from (private."users_row"(users.id)).online
       and "lastSeen" is not distinct from (private."users_row"(users.id))."lastSeen"
       and following is not distinct from (private."users_row"(users.id)).following
       and "closeFriends" is not distinct from (private."users_row"(users.id))."closeFriends"
       and settings is not distinct from (private."users_row"(users.id)).settings)
      or
      -- admin syncing a bot profile's identity fields
      (public.is_admin()
       and (private."users_row"(users.id))."isBot"
       and status is not distinct from (private."users_row"(users.id)).status
       and verified is not distinct from (private."users_row"(users.id)).verified
       and cover is not distinct from (private."users_row"(users.id)).cover
       and work is not distinct from (private."users_row"(users.id)).work
       and education is not distinct from (private."users_row"(users.id)).education
       and "currentCity" is not distinct from (private."users_row"(users.id))."currentCity"
       and hometown is not distinct from (private."users_row"(users.id)).hometown
       and relationship is not distinct from (private."users_row"(users.id)).relationship
       and website is not distinct from (private."users_row"(users.id)).website
       and nickname is not distinct from (private."users_row"(users.id)).nickname
       and dob is not distinct from (private."users_row"(users.id)).dob
       and gender is not distinct from (private."users_row"(users.id)).gender
       and online is not distinct from (private."users_row"(users.id)).online
       and "lastSeen" is not distinct from (private."users_row"(users.id))."lastSeen"
       and following is not distinct from (private."users_row"(users.id)).following
       and "closeFriends" is not distinct from (private."users_row"(users.id))."closeFriends"
       and settings is not distinct from (private."users_row"(users.id)).settings)
    )
  );

-- Delete ladder: self only while active (a suspended/banned user
-- cannot delete-and-resurrect); admins delete BOT profiles (Bot
-- panel teardown); human accounts are superadmin-only and a
-- superadmin is never deletable through the API.
drop policy if exists users_delete_self_admin on public.users;
create policy users_delete_self_admin on public.users
  for delete to authenticated
  using (
    (id = (select auth.uid())::text
     and coalesce(status, 'active') = 'active')
    or (public.is_admin() and "isBot")
    or (public.is_superadmin()
        and id <> (select auth.uid())::text
        and role <> 'superadmin'
        and not "isBot")
  );

-- Drop the exposed public copies. This must wait until after
-- section 3: the pre-existing users_update_self_admin /
-- users_update_superadmin policies still reference
-- public."users_row" until section 3 recreates them against
-- private."users_row", so dropping in section 1 fails on that
-- dependency. Nothing may reference the public copies now; if
-- this errors, a policy was missed — roll back and investigate,
-- do NOT add CASCADE. IF EXISTS keeps a re-run idempotent.
drop function if exists public."conversations_row"(text);
drop function if exists public."events_row"(text);
drop function if exists public."friendships_row"(text);
drop function if exists public."groupRequests_row"(text);
drop function if exists public."groups_row"(text);
drop function if exists public."messages_row"(text);
drop function if exists public."pages_row"(text);
drop function if exists public."posts_row"(text);
drop function if exists public."reviews_row"(text);
drop function if exists public."stories_row"(text);
drop function if exists public."users_row"(text);

-- ---------------------------------------------------------------------
-- 4. Moderator content deletion (F4).
-- ---------------------------------------------------------------------
drop policy if exists posts_delete on public.posts;
create policy posts_delete on public.posts
  for delete to authenticated
  using (
    "authorId" = (select auth.uid())::text
    or public.is_moderator()
  );

drop policy if exists messages_delete on public.messages;
create policy messages_delete on public.messages
  for delete to authenticated
  using (public.is_moderator());

-- Comment/reply removal: moderator exception. Both helpers become
-- `stable` (they now consult is_moderator()).
create or replace function public.replies_delta_ok(p_old_el jsonb, p_new_el jsonb, p_uid text, p_post_author text)
returns boolean
language sql stable set search_path = public as $$
  select (p_new_el - 'replies') = (p_old_el - 'replies')
    and (
      ( -- append one reply authored by the caller
        jsonb_array_length(coalesce(p_new_el->'replies', '[]'::jsonb))
          = jsonb_array_length(coalesce(p_old_el->'replies', '[]'::jsonb)) + 1
        and not exists (
          select 1
          from jsonb_array_elements(coalesce(p_old_el->'replies', '[]'::jsonb)) r
          where not exists (
            select 1
            from jsonb_array_elements(coalesce(p_new_el->'replies', '[]'::jsonb)) r2
            where r2 = r))
        and exists (
          select 1
          from jsonb_array_elements(coalesce(p_new_el->'replies', '[]'::jsonb)) r
          where (r->>'authorId') = p_uid
            and not exists (
              select 1
              from jsonb_array_elements(coalesce(p_old_el->'replies', '[]'::jsonb)) r2
              where (r2->>'id') = (r->>'id')))
      )
      or
      ( -- remove one reply (its author, the post author, or a moderator)
        jsonb_array_length(coalesce(p_new_el->'replies', '[]'::jsonb))
          = jsonb_array_length(coalesce(p_old_el->'replies', '[]'::jsonb)) - 1
        and not exists (
          select 1
          from jsonb_array_elements(coalesce(p_old_el->'replies', '[]'::jsonb)) r
          where not exists (
            select 1
            from jsonb_array_elements(coalesce(p_new_el->'replies', '[]'::jsonb)) r2
            where r2 = r))
        and exists (
          select 1
          from jsonb_array_elements(coalesce(p_old_el->'replies', '[]'::jsonb)) r
          where ((r->>'authorId') = p_uid or p_post_author = p_uid
                 or public.is_moderator())
            and not exists (
              select 1
              from jsonb_array_elements(coalesce(p_new_el->'replies', '[]'::jsonb)) r2
              where (r2->>'id') = (r->>'id')))
      )
    )
$$;
revoke execute on function public.replies_delta_ok(jsonb, jsonb, text, text) from public, anon;
grant execute on function public.replies_delta_ok(jsonb, jsonb, text, text) to authenticated;

create or replace function public.comments_delta_ok(p_old jsonb, p_new jsonb, p_uid text, p_post_author text)
returns boolean
language sql stable set search_path = public as $$
  with o_el as (
    select e from jsonb_array_elements(coalesce(p_old, '[]'::jsonb)) e),
  n_el as (
    select e from jsonb_array_elements(coalesce(p_new, '[]'::jsonb)) e),
  added as (
    select e from n_el
    where not exists (
      select 1 from o_el where (o_el.e->>'id') = (n_el.e->>'id'))),
  removed as (
    select e from o_el
    where not exists (
      select 1 from n_el where (n_el.e->>'id') = (o_el.e->>'id'))),
  changed as (
    select o_el.e as oe, n_el.e as ne
    from o_el join n_el on (n_el.e->>'id') = (o_el.e->>'id')
    where n_el.e is distinct from o_el.e)
  select
    (select count(*) from added) = 0
      and (select count(*) from removed) = 0
      and (select count(*) from changed) = 0
    or (
      (select count(*) from added) = 1
      and (select count(*) from removed) = 0
      and (select count(*) from changed) = 0
      and (select bool_and((e->>'authorId') = p_uid
                           and coalesce(e->'replies', '[]'::jsonb) = '[]'::jsonb)
             from added)
    )
    or (
      (select count(*) from removed) = 1
      and (select count(*) from added) = 0
      and (select count(*) from changed) = 0
      and (select bool_and((e->>'authorId') = p_uid or p_post_author = p_uid
                           or public.is_moderator())
             from removed)
    )
    or (
      (select count(*) from changed) = 1
      and (select count(*) from added) = 0
      and (select count(*) from removed) = 0
      and (select bool_and(public.replies_delta_ok(oe, ne, p_uid, p_post_author))
             from changed)
    )
$$;
revoke execute on function public.comments_delta_ok(jsonb, jsonb, text, text) from public, anon;
grant execute on function public.comments_delta_ok(jsonb, jsonb, text, text) to authenticated;

-- ---------------------------------------------------------------------
-- 5. reports_insert pins (F5).
-- ---------------------------------------------------------------------
drop policy if exists reports_insert on public.reports;
create policy reports_insert on public.reports
  for insert to authenticated
  with check (
    "reporterId" = (select auth.uid())::text
    and status = 'pending'
    and decision is null
    and coalesce(appeal ->> 'status', 'none') = 'none'
    and "targetType" in ('post', 'comment', 'message', 'user')
    and length(reason) <= 1000
    and public.writer_status_ok()
  );

-- ---------------------------------------------------------------------
-- 6. Re-assert the applied email/botSettings lockdowns (F7 drift
--    guard; idempotent if already in force).
-- ---------------------------------------------------------------------
drop policy if exists bot_settings_select on public."botSettings";
create policy bot_settings_select on public."botSettings"
  for select to authenticated
  using (public.is_admin());

revoke select on public.users from authenticated;
grant select (
  id, name, username, bio, avatar, cover, work, education,
  "currentCity", hometown, relationship, website, nickname,
  dob, gender, role, "isBot", "botId", status, verified,
  online, "lastSeen", "createdAt", followers, following,
  "closeFriends", settings
) on public.users to authenticated;

commit;

-- =====================================================================
-- VERIFICATION (after applying; SQL editor + REST probes)
--
-- SQL editor (read-only):
--   -- no public *_row functions remain:
--   select proname from pg_proc p join pg_namespace n
--     on n.oid = p.pronamespace
--    where n.nspname = 'public' and proname like '%\_row';
--   -- expect: 0 rows
--   -- private fetchers exist, anon cannot execute:
--   select proname,
--     has_function_privilege('authenticated', oid, 'execute') as auth_x,
--     has_function_privilege('anon', oid, 'execute') as anon_x
--     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
--    where n.nspname = 'private' order by proname;
--   -- expect: auth_x = true, anon_x = false for every row
--   -- tombstone table is deny-all:
--   select policyname from pg_policies
--    where schemaname = 'public' and tablename = 'deletedUsers';
--   -- expect: 0 rows
--
-- REST probes (publishable key + tokens; normal test user first):
--   POST /rest/v1/rpc/users_row    {"p_id":"<any uid>"}   -> 404
--   POST /rest/v1/rpc/messages_row {"p_id":"<any id>"}    -> 404
--   POST /rest/v1/rpc/is_admin     {}                     -> 200 false
--   (anon) POST /rest/v1/rpc/is_admin {}                  -> 401
--   PATCH /rest/v1/users?id=eq.<own id> {"role":"admin"}  -> 403/0 rows
--   PATCH /rest/v1/users?id=eq.<own id> {"verified":true} -> 403/0 rows
--   GET  /rest/v1/botSecrets?select=id                    -> []
--   GET  /rest/v1/adminLogs?select=id                     -> []
--   POST /rest/v1/rpc/admin_user_emails {}                -> []
--   As a MODERATOR test user: delete a throwaway post/comment/
--   reported message through the Admin UI -> actually gone after
--   reload (not just toasted).
--   As a plain ADMIN test user: PATCH a superadmin's status ->
--   0 rows; DELETE a normal user -> 0 rows; DELETE a bot profile
--   -> works. As SUPERADMIN: set-role on a normal user works;
--   set-role on another superadmin / self -> 0 rows.
--   App smoke: register a fresh account (profile insert passes),
--   Google first sign-in, follow/unfollow, edit profile, bot
--   create/edit/delete, runner cycle, report + appeal flow.
--
-- =====================================================================
-- OPTIONAL, COMMENTED — bots.personality lockdown (needs app patch
-- FIRST, same pattern as fix-user-email-exposure.sql):
--   1. src/api.js fetchBots + runner copies: explicit column list
--      WITHOUT personality/limits/model/provider for the general
--      mirror; Bot panel reads full rows via an admin-only RPC
--      admin_bots() (is_admin() gate, like admin_user_emails);
--      saveBot's upsert RETURNING must name the granted columns.
--   2. Only then:
--        revoke select on public.bots from authenticated;
--        grant select (id, name, username, avatar, bio, "isBot",
--                      active, "createdAt")
--          on public.bots to authenticated;
--      (select=* / RETURNING * on bots then 403s by design.)
-- =====================================================================
