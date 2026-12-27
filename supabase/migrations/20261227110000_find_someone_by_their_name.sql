-- Dec 27 — "why can I not tag Leo??" (Kathryn, build 121).
--
-- Friend search matched p.username only. Rex shows people by display_name
-- almost everywhere — the feed, a card's byline, a profile header — so the
-- name you read on screen was the one name you could not search for. Typing a
-- real name found nobody unless it happened to also be their username, and the
-- screen said "no one found", which reads as "they aren't on Rex".
--
-- Both copies had it. search_profiles is the app's (reads auth.uid() itself);
-- search_profiles_for is the website's (takes the caller explicitly, locked to
-- service_role). They have drifted before, so both are rewritten here from the
-- same body.
--
-- Note this does not by itself fix tagging in a comment: MentionPicker offers
-- friends only, and filters that list in Swift rather than through this
-- function. If Leo is not yet a friend he still will not appear there. This
-- fixes finding him in order to become friends, which is the step before.
--
-- Ranking, because a substring match on two columns returns a lot: whoever the
-- query names most exactly comes first.
--   1. the username typed in full
--   2. a username that starts with it
--   3. a display name that starts with it
--   4. everything else that contains it anywhere
-- then alphabetically inside each band, so the order is stable between calls.

create or replace function public.search_profiles(_query text, _limit int default 10)
returns table(id uuid, username text, display_name text, avatar_url text)
language sql
stable
security definer
set search_path = public
as $$
  select p.id, p.username, p.display_name, p.avatar_url
  from public.profiles p
  where auth.uid() is not null
    and p.id <> auth.uid()
    and length(btrim(_query)) >= 2
    and (p.username ilike '%' || btrim(_query) || '%'
         or coalesce(p.display_name, '') ilike '%' || btrim(_query) || '%')
  order by
    case
      when lower(p.username) = lower(btrim(_query)) then 0
      when p.username ilike btrim(_query) || '%' then 1
      when coalesce(p.display_name, '') ilike btrim(_query) || '%' then 2
      else 3
    end,
    coalesce(p.display_name, p.username) asc,
    p.username asc
  limit least(greatest(_limit, 1), 25);
$$;

create or replace function public.search_profiles_for(_caller uuid, _query text, _limit integer default 10)
returns table(id uuid, username text, display_name text, avatar_url text)
language sql
stable
security definer
set search_path to 'public'
as $$
  select p.id, p.username, p.display_name, p.avatar_url
  from public.profiles p
  where _caller is not null
    and p.id <> _caller
    and length(btrim(_query)) >= 2
    and (p.username ilike '%' || btrim(_query) || '%'
         or coalesce(p.display_name, '') ilike '%' || btrim(_query) || '%')
  order by
    case
      when lower(p.username) = lower(btrim(_query)) then 0
      when p.username ilike btrim(_query) || '%' then 1
      when coalesce(p.display_name, '') ilike btrim(_query) || '%' then 2
      else 3
    end,
    coalesce(p.display_name, p.username) asc,
    p.username asc
  limit least(greatest(_limit, 1), 25);
$$;

-- The grants these two had before are not restated: create or replace keeps a
-- function's existing privileges, and search_profiles_for is deliberately
-- service_role only. Restating them here risks widening that by accident.
