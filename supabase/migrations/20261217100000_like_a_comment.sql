-- Dec 17 — "would also like to be able to like comments."
--
-- Blast suggestions have had this since 7 September (request_comment_likes):
-- the one place in the app where a comment can be liked. Everywhere else a
-- comment is a dead end — you can reply to it, which puts another comment in
-- the thread, or say nothing. "Agreed" does not deserve its own paragraph.
--
-- Two tables rather than one, for the same reason writeComment switches on
-- `isWant`: a comment on a Rex lives in recommendation_comments and a comment
-- on a want lives in want_comments, they are separate tables with separate
-- ids, and one likes table cannot hold a foreign key to both. Shaped exactly
-- like request_comment_likes so all three read the same way.

create table if not exists public.recommendation_comment_likes (
  id uuid primary key default gen_random_uuid(),
  comment_id uuid not null references public.recommendation_comments(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (comment_id, user_id)
);

create index if not exists recommendation_comment_likes_comment_idx
  on public.recommendation_comment_likes (comment_id);

alter table public.recommendation_comment_likes enable row level security;

-- Same rule as request_comment_likes: if you can see the comment, you can see
-- who liked it. Anything stricter shows a count that doesn't match the faces.
drop policy if exists "recommendation_comment_likes readable with the comment"
  on public.recommendation_comment_likes;
create policy "recommendation_comment_likes readable with the comment"
  on public.recommendation_comment_likes for select
  using (exists (select 1 from public.recommendation_comments c where c.id = comment_id));

drop policy if exists "recommendation_comment_likes are your own to write"
  on public.recommendation_comment_likes;
create policy "recommendation_comment_likes are your own to write"
  on public.recommendation_comment_likes for all
  using (user_id = auth.uid())
  with check (user_id = auth.uid());


create table if not exists public.want_comment_likes (
  id uuid primary key default gen_random_uuid(),
  comment_id uuid not null references public.want_comments(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (comment_id, user_id)
);

create index if not exists want_comment_likes_comment_idx
  on public.want_comment_likes (comment_id);

alter table public.want_comment_likes enable row level security;

drop policy if exists "want_comment_likes readable with the comment"
  on public.want_comment_likes;
create policy "want_comment_likes readable with the comment"
  on public.want_comment_likes for select
  using (exists (select 1 from public.want_comments c where c.id = comment_id));

drop policy if exists "want_comment_likes are your own to write"
  on public.want_comment_likes;
create policy "want_comment_likes are your own to write"
  on public.want_comment_likes for all
  using (user_id = auth.uid())
  with check (user_id = auth.uid());
