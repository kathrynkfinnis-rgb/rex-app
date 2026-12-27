-- Dec 27 — "suggest another way to share collections with friends", and the
-- answer chosen: send it to one named person, as a pointer to your list
-- rather than a copy of it. You go on editing; they see what you edit.
--
-- Today a collection reaches people two ways, and neither is addressed to
-- anybody: the visibility enum (draft / friends / public), which is a
-- standing rule about who may look, and the iOS share sheet, which hands out
-- a find-rex.com link and leaves Rex entirely. There has never been a "send
-- this to Phoebe".
--
-- Kept separate from list_collaborators on purpose. That table already
-- exists and means "can co-edit"; this one means "I sent you this to look
-- at". Overloading one for the other would make every send an invitation to
-- edit, which is not what was asked for. (Worth knowing while you are here:
-- list_collaborators is wired as far as RexAPI.fetchCollaboratingLists and
-- has no caller — the co-edit half was built and never surfaced.)
create table if not exists public.list_shares (
  id uuid primary key default gen_random_uuid(),
  list_id uuid not null references public.hitlist_lists(id) on delete cascade,
  -- profiles, not auth.users, and deliberately. Migration
  -- 20260825000000 is the note on why: PostgREST will not infer a
  -- relationship through a shared FK to auth.users, so an embed like
  -- profiles!list_shares_sender_id_fkey(...) cannot resolve and 400s the
  -- whole query rather than just the embedded part. That was found live,
  -- as "Couldn't load your feed (400)", the last time a table was created
  -- this way. profiles.id is the same uuid, so auth.uid() comparisons in
  -- the policies below are unaffected.
  sender_id uuid not null references public.profiles(id) on delete cascade,
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  note text,
  created_at timestamptz not null default now(),
  -- Set when the recipient opens it, so "sent to you" can carry a dot
  -- without a second table to track it.
  seen_at timestamptz,
  -- One send per person per list. Sending again should not stack up rows;
  -- the app upserts on this pair.
  unique (list_id, recipient_id),
  constraint list_shares_not_yourself check (sender_id <> recipient_id)
);

create index if not exists list_shares_recipient_idx
  on public.list_shares (recipient_id, created_at desc);
create index if not exists list_shares_list_idx
  on public.list_shares (list_id);

grant select, insert, update, delete on public.list_shares to authenticated;
grant all on public.list_shares to service_role;
alter table public.list_shares enable row level security;

-- Both ends can see the row: the sender to know it went, the recipient to
-- have received it.
drop policy if exists "list_shares visible to both ends" on public.list_shares;
create policy "list_shares visible to both ends"
  on public.list_shares for select to authenticated
  using (sender_id = auth.uid() or recipient_id = auth.uid());

-- Sending requires three things at once: you are the sender, the list is
-- yours, and you are friends. Checked in the policy rather than the client,
-- because a client check is a suggestion.
drop policy if exists "send your own lists to friends" on public.list_shares;
create policy "send your own lists to friends"
  on public.list_shares for insert to authenticated
  with check (
    sender_id = auth.uid()
    and exists (
      select 1 from public.hitlist_lists l
       where l.id = list_id and l.user_id = auth.uid()
    )
    and public.are_friends(auth.uid(), recipient_id)
  );

-- The recipient marks it seen. Only ever their own row, and the with-check
-- keeps them from reassigning it to somebody else while they are there.
drop policy if exists "recipients mark a share seen" on public.list_shares;
create policy "recipients mark a share seen"
  on public.list_shares for update to authenticated
  using (recipient_id = auth.uid())
  with check (recipient_id = auth.uid());

-- Either end can undo it: the sender unsends, the recipient dismisses.
drop policy if exists "either end can remove a share" on public.list_shares;
create policy "either end can remove a share"
  on public.list_shares for delete to authenticated
  using (sender_id = auth.uid() or recipient_id = auth.uid());


-- ===================================================== seeing what was sent
-- A pointer is only a pointer if it opens. A draft collection is readable
-- by nobody but its owner, so without this the notification would arrive
-- and the list behind it would 404 — which is the worst version of this
-- feature: a thing you have been given and cannot look at.
--
-- Additive. Postgres ORs policies of the same command together, so this
-- widens SELECT without touching the owner, friends-visibility, public or
-- collaborator rules already in place.
drop policy if exists "Lists sent to you are readable" on public.hitlist_lists;
create policy "Lists sent to you are readable"
  on public.hitlist_lists for select to authenticated
  using (exists (
    select 1 from public.list_shares s
     where s.list_id = hitlist_lists.id and s.recipient_id = auth.uid()
  ));

-- can_view_list is the same question asked from the server side, and the
-- two must agree or a list opens in one place and not the other. Rewritten
-- whole rather than patched: it is security definer, so the body below is
-- the authority on who may look.
create or replace function public.can_view_list(_list uuid, _user uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.hitlist_lists l
     where l.id = _list
       and (
         l.user_id = _user
         or l.visibility = 'public'
         or (l.visibility = 'friends' and public.are_friends(_user, l.user_id))
         or exists (
              select 1 from public.list_collaborators c
               where c.list_id = l.id and c.user_id = _user
            )
         or exists (
              select 1 from public.list_shares s
               where s.list_id = l.id and s.recipient_id = _user
            )
       )
  );
$$;


-- ============================================================ the telling
-- entity_type 'list' and entity_id the list, so a tap opens the collection
-- itself rather than a inbox the app would then have to explain.
--
-- 'list_shared' has no column in notification_preferences, and that is the
-- intended behaviour rather than an omission: notif_pref_enabled ends in
-- ELSE true, so a type it has not been taught is on. A switch for it can be
-- added later without touching this.
create or replace function public.tg_notify_list_shared()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
DECLARE
  list_name text;
BEGIN
  IF NOT public.notif_pref_enabled(NEW.recipient_id, 'list_shared') THEN
    RETURN NEW;
  END IF;

  SELECT name INTO list_name FROM public.hitlist_lists WHERE id = NEW.list_id;

  INSERT INTO public.notifications (user_id, actor_id, type, entity_type, entity_id, data)
  VALUES (
    NEW.recipient_id,
    NEW.sender_id,
    'list_shared',
    'list',
    NEW.list_id,
    jsonb_build_object(
      'title', coalesce(list_name, 'a collection'),
      -- The sender's own words, where there were any. Trimmed to a preview
      -- length here so the push does not have to.
      'preview', left(coalesce(NEW.note, ''), 140)
    )
  );
  RETURN NEW;
END;
$$;

revoke all on function public.tg_notify_list_shared() from public, anon, authenticated;

drop trigger if exists notify_list_shared on public.list_shares;
create trigger notify_list_shared
  after insert on public.list_shares
  for each row execute function public.tg_notify_list_shared();
