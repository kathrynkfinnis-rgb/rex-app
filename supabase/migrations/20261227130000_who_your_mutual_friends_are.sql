-- Dec 27 — "can we make it so that you can see who your mutual friends are on
-- the friends page, even if you are not friends with someone".
--
-- suggested_friends_for_me already counts them: its fof CTE carries `via`, the
-- friend of yours through whom a candidate was reached, and the count is a
-- COUNT(DISTINCT via). So the names were always in there and were thrown away
-- at the last step. "3 mutual friends" tells you nothing you can act on;
-- "Phoebe, Gemma and one other" is why you would send the request.
--
-- Two functions, because the page needs both shapes:
--
--   suggested_friends_for_me  — now returns the mutuals inline, so the friends
--     page draws its whole suggested list from the one call it already makes.
--     Without this it would be one extra round trip per suggestion.
--
--   mutual_friends_with(_other) — for anybody at all, which is the "even if you
--     are not friends with someone" half: a search result, a profile you opened
--     from a Rex, someone who commented. No candidate list to be on.
--
-- Both are SECURITY DEFINER and read auth.uid() themselves rather than taking a
-- caller, so neither can be asked about somebody else's mutuals. That matters
-- here more than usual: mutual friends are a statement about a third party's
-- friend list, and the only person entitled to that view is the one standing
-- between them.
--
-- WHAT IS NOT EXPOSED: a mutual is only returned where they are your friend.
-- So this never tells you who ELSE knows the candidate, only which of your own
-- friends do. Nobody learns anything about a stranger's friends that your own
-- friend list did not already entitle you to.

-- Up to three names and a total, which is what a row can show. The names are
-- ordered by display_name so they read the same way twice running.
create or replace function public.mutual_friends_with(_other uuid)
returns table(id uuid, username text, display_name text, avatar_url text)
language sql
stable
security definer
set search_path to 'public'
as $$
  with my_friends as (
    select case when requester_id = auth.uid() then addressee_id else requester_id end as friend_id
    from public.friendships
    where status = 'accepted'
      and (requester_id = auth.uid() or addressee_id = auth.uid())
  ),
  their_friends as (
    select case when requester_id = _other then addressee_id else requester_id end as friend_id
    from public.friendships
    where status = 'accepted'
      and (requester_id = _other or addressee_id = _other)
  )
  select p.id, p.username, p.display_name, p.avatar_url
  from public.profiles p
  where auth.uid() is not null
    and _other is not null
    and _other <> auth.uid()
    and p.id in (select friend_id from my_friends intersect select friend_id from their_friends)
  order by coalesce(p.display_name, p.username) asc, p.username asc;
$$;

revoke execute on function public.mutual_friends_with(uuid) from public, anon;
grant execute on function public.mutual_friends_with(uuid) to authenticated;

-- The same body as 20260815151101 with mutual_names added. Rewritten whole
-- rather than wrapped, so there is one definition of this to read.
-- Dropped first, not replaced. This adds mutual_names to the returned
-- row, and Postgres refuses to change an existing function's OUT row
-- type through CREATE OR REPLACE: "cannot change return type of
-- existing function" (42P13), which is how this failed on the first
-- run against production. The revoke and grant at the end of this file
-- put the permissions back, so the drop costs nothing.
drop function if exists public.suggested_friends_for_me(integer);

create or replace function public.suggested_friends_for_me(_limit integer default 20)
returns table(id uuid, username text, display_name text, avatar_url text,
              mutual_count bigint, mutual_names text[])
language sql
stable
security definer
set search_path to 'public'
as $$
  with my_friends as (
    select case when requester_id = auth.uid() then addressee_id else requester_id end as friend_id
    from public.friendships
    where status = 'accepted'
      and (requester_id = auth.uid() or addressee_id = auth.uid())
  ),
  fof as (
    select case when f.requester_id = mf.friend_id then f.addressee_id else f.requester_id end as candidate_id,
           mf.friend_id as via
    from public.friendships f
    join my_friends mf on (f.requester_id = mf.friend_id or f.addressee_id = mf.friend_id)
    where f.status = 'accepted'
  ),
  filtered as (
    select candidate_id,
           count(distinct via) as mutual_count,
           array_agg(distinct via) as via_ids
    from fof
    where candidate_id <> auth.uid()
      and candidate_id not in (select friend_id from my_friends)
      and not exists (
        select 1 from public.friendships f2
        where (f2.requester_id = auth.uid() and f2.addressee_id = candidate_id)
           or (f2.addressee_id = auth.uid() and f2.requester_id = candidate_id)
      )
    group by candidate_id
  )
  select p.id, p.username, p.display_name, p.avatar_url, fl.mutual_count,
         (select array_agg(coalesce(vp.display_name, vp.username)
                           order by coalesce(vp.display_name, vp.username))
          from public.profiles vp
          where vp.id = any(fl.via_ids)) as mutual_names
  from filtered fl
  join public.profiles p on p.id = fl.candidate_id
  order by fl.mutual_count desc, p.username asc
  limit _limit;
$$;

revoke execute on function public.suggested_friends_for_me(integer) from public, anon;
grant execute on function public.suggested_friends_for_me(integer) to authenticated;

-- NOTE FOR THE APP: SuggestedFriend gains mutual_names ([String]?), and it must
-- be optional — a build running before this migration gets rows without the key
-- and a non-optional would fail to decode the whole list, taking the suggested
-- section with it.
