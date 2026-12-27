-- Dec 27 - anonymised friend-of-friend pins on the map, decided with
-- Kathryn today: ON by default with a switch, and a pin shows the place
-- and the rating only. No name, no avatar, and no note.
--
-- The note is left out deliberately rather than forgotten. Notes are where
-- people write "went with Mum for her birthday", so a note would leak the
-- identity the rest of this is at pains to withhold.
--
-- ===================================================== what this widens
-- Worth stating plainly, because it is the whole of the consent question:
-- recommendations have no per-item privacy flag. Every Rex is visible to
-- the author's friends, and that is the only setting there has ever been.
-- So this genuinely widens the audience for things people already posted,
-- and the profile switch below is the only control they have over it.
-- On by default was Kathryn's call, made with that said; it wants a line
-- in the release notes and a switch people can find.
alter table public.profiles
  add column if not exists share_to_friends_of_friends boolean not null default true;

comment on column public.profiles.share_to_friends_of_friends is
  'Dec 27 2026 - whether this person''s place Rexes appear as anonymised '
  'pins to friends-of-friends. On by default. Never exposes name, avatar '
  'or note - see map_places_from_friends_of_friends().';


-- ============================================== why a function, not a policy
-- The obvious implementation is to loosen the SELECT policy on
-- recommendations to include friends-of-friends. That would be a mistake,
-- and a quiet one: RexAPI.fetchMapPlaces embeds
-- profiles!recommendations_user_id_fkey(username,display_name,avatar_url)
-- on every row it fetches. Widen the policy and the existing query hands
-- the wider circle names and avatars - the exact thing "anonymised" rules
-- out - without a line of client code changing.
--
-- So: a SECURITY DEFINER function that never selects user_id at all.
-- What is not returned cannot leak through an embed, a join, or the next
-- person to touch the client.
--
-- Aggregated per place rather than per Rex, which also means a place two
-- friends-of-friends both like arrives as one pin with one averaged
-- rating rather than two pins that could be told apart.
--
-- Known and accepted: where exactly one friend-of-friend has Rex'd a
-- place, the averaged rating IS that person's rating. The pin is still
-- nameless, but it is not plausible deniability. A minimum of two would
-- fix that and would also empty the map, so it is not imposed here.
create or replace function public.map_places_from_friends_of_friends()
returns table (
  item_id uuid,
  title text,
  subtitle text,
  type text,
  genre text,
  address text,
  lat double precision,
  lng double precision,
  image_url text,
  chain_key text,
  avg_rating numeric,
  rexer_count bigint
)
language sql
stable
security definer
set search_path = public
as $$
  with my_friends as (
    select case when requester_id = auth.uid() then addressee_id else requester_id end as friend_id
      from public.friendships
     where status = 'accepted'
       and (requester_id = auth.uid() or addressee_id = auth.uid())
  ),
  -- Same shape as suggested_friends_for_me's fof CTE, so the two agree on
  -- what "a friend of a friend" means.
  fof as (
    select distinct
           case when f.requester_id = mf.friend_id then f.addressee_id else f.requester_id end as person_id
      from public.friendships f
      join my_friends mf
        on (f.requester_id = mf.friend_id or f.addressee_id = mf.friend_id)
     where f.status = 'accepted'
  ),
  eligible as (
    select person_id from fof
     where person_id <> auth.uid()
       -- A direct friend's places already arrive as ordinary pins, with
       -- their name on them. Including them here would double the pin and
       -- anonymise someone you can see by name anyway.
       and person_id not in (select friend_id from my_friends)
       and exists (
             select 1 from public.profiles p
              where p.id = person_id
                and p.share_to_friends_of_friends
           )
  )
  select i.id, i.title, i.subtitle, i.type, i.genre, i.address,
         i.lat, i.lng, i.image_url, i.chain_key,
         round(avg(r.rating)::numeric, 1) as avg_rating,
         count(*) as rexer_count
    from public.recommendations r
    join public.items i on i.id = r.item_id
   where r.user_id in (select person_id from eligible)
     and i.lat is not null
     and i.lng is not null
     -- Anything you or a friend has already Rex'd is on the map properly,
     -- with a name attached. This shelf is for the places that are not.
     and not exists (
           select 1 from public.recommendations mine
            where mine.item_id = i.id
              and (mine.user_id = auth.uid()
                   or mine.user_id in (select friend_id from my_friends))
         )
   group by i.id, i.title, i.subtitle, i.type, i.genre, i.address,
            i.lat, i.lng, i.image_url, i.chain_key
$$;

-- Callable by signed-in people only. It is security definer, so it reads
-- past RLS by design; auth.uid() inside it is what keeps one person's
-- call from returning another person's circle.
revoke all on function public.map_places_from_friends_of_friends() from public, anon;
grant execute on function public.map_places_from_friends_of_friends() to authenticated;
