-- Dec 27 — "please enable adding collections as a response to a blast".
--
-- A response to a blast is a row in request_comments, and it could already
-- carry one item: suggested_item_id, set when you attach a Rex to your reply.
-- A collection is the better answer to a lot of blasts — "where should we eat
-- in Lisbon?" is answered by a list of eight places, not by eight separate
-- replies — and until now the only way to send one was to paste a share link
-- into the body, which leaves the app and reads as a URL rather than as a
-- collection.
--
-- The column is a sibling of suggested_item_id, not a replacement: a reply can
-- carry an item, a collection, or neither. Nothing stops it carrying both,
-- because nothing needs to.
--
-- ON DELETE SET NULL matches suggested_item_id: deleting a collection should
-- leave the reply's words standing rather than take the whole response with it.

alter table public.request_comments
  add column if not exists suggested_list_id uuid
    references public.hitlist_lists(id) on delete set null;

-- Reading a reply means reading the collection it points at, and hitlist_lists'
-- own policies decide whether the reader may. A collection attached while it
-- was visible to friends and later set back to draft stops resolving for
-- everyone but its owner, which is the same promise the share pages make.
create index if not exists request_comments_suggested_list_id_idx
  on public.request_comments(suggested_list_id)
  where suggested_list_id is not null;

-- The blast-comment notification (20260729202336) announces a reply with
-- 'has_suggestion', computed from suggested_item_id alone, so a reply carrying
-- only a collection would announce itself as a bare comment.
--
-- The body below is tg_notify_blast_comment exactly as it stands today with
-- that one expression widened, so applying this file twice is the same as
-- applying it once. Everything else — the notif_pref_enabled check, the
-- preview, the title, and the type/entity_type/entity_id/data column names
-- this schema's notifications table actually uses — is carried over unchanged.
CREATE OR REPLACE FUNCTION public.tg_notify_blast_comment()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE owner_id uuid; owner_title text;
BEGIN
  SELECT user_id, title INTO owner_id, owner_title FROM public.requests WHERE id = NEW.request_id;
  IF owner_id IS NULL OR owner_id = NEW.user_id THEN RETURN NEW; END IF;
  IF NOT public.notif_pref_enabled(owner_id, 'blast_comment') THEN RETURN NEW; END IF;

  INSERT INTO public.notifications (user_id, actor_id, type, entity_type, entity_id, data)
  VALUES (owner_id, NEW.user_id, 'blast_comment', 'request', NEW.request_id,
          jsonb_build_object('preview', left(NEW.body, 140), 'title', owner_title,
                             'has_suggestion',
                             NEW.suggested_item_id IS NOT NULL
                               OR NEW.suggested_list_id IS NOT NULL));
  RETURN NEW;
END;
$$;
