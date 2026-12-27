// Oct 12 — "can we be able to paste in a link to an insta or tiktok video and
// pull out a Rex (e.g. recipes)."
//
// What is actually reachable, checked against both platforms rather than
// assumed:
//
//   TikTok   — https://www.tiktok.com/oembed is public, needs no key, and its
//              `title` field is the post's full caption. For a recipe video the
//              caption usually IS the recipe.
//   Instagram— the post page serves og:title and og:description to a
//              server-side fetch, and og:description carries the caption. Its
//              own oEmbed now needs a Facebook app token, so that is used only
//              if one has been configured.
//
// What is NOT reachable, and the reason this function reads captions rather
// than videos: the spoken steps and the on-screen text live in the video file.
// Getting at those means downloading the video from a platform whose terms
// forbid it, then transcribing and OCRing it. So a caption-less post returns an
// honest "there was nothing to read here" rather than an invented recipe.
//
// Instagram caps og:description at 400 characters. A long method gets cut off
// mid-sentence, and the caller is told when that has probably happened so the
// person can paste the rest themselves — far better than silently saving three
// quarters of a recipe.

import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const EXTRACT_TOOL = {
  name: "extract_rex",
  description: "Return the recommendation described by this social post.",
  input_schema: {
    type: "object",
    required: ["category", "title"],
    properties: {
      category: {
        type: "string",
        enum: ["recipe", "place", "book", "movie", "tv", "podcast", "event", "other"],
        description:
          "What the post is recommending. 'recipe' for anything cooked, 'place' for a venue you could visit, 'other' when it is a product or does not fit.",
      },
      title: {
        type: "string",
        description:
          "What the thing is called — the dish, the restaurant, the book. Not the caption's first line, and never the account's name unless the account IS the subject.",
      },
      recipeText: {
        type: ["string", "null"],
        description:
          "Only for category 'recipe'. The recipe as plain text, ingredients then method, one per line, copied from the caption. Never invent a quantity or a step that is not written there. Null if the caption names a dish but does not give the recipe.",
      },
      note: {
        type: ["string", "null"],
        description:
          "One or two sentences on why it is worth trying, in the poster's own sense but your words. Null if the caption says nothing beyond the name.",
      },
      searchHint: {
        type: ["string", "null"],
        description:
          "For 'place', the venue name plus its city or neighbourhood if the text gives one, as you would type it into a maps search. For 'event', the venue it is on at, plus its city. Null otherwise.",
      },
      confident: {
        type: "boolean",
        description:
          "False when the caption is too thin to tell what is being recommended — hashtags only, or just an emoji. The caller will ask the person rather than guess.",
      },
    },
  },
} as const;

const PROMPT = `You read a pasted link's text — the caption of an Instagram or TikTok post, or the readable part of a web page — and work out what it is recommending, so it can be saved to a recommendations app.

Captions are messy: hashtags, @mentions, emoji, line breaks used as decoration, and a lot of words that are not about the subject. Work from what is actually written.

Rules that matter:
- Copy recipes, do not write them. If the caption lists ingredients and steps, reproduce them faithfully including quantities. If it only names a dish, set recipeText to null — a plausible-looking invented recipe is the worst thing you could return here.
- The title is the thing, not the sentence. "The best carbonara you'll ever make 🍝" is a recipe titled "Carbonara".
- An account name is not a title unless the post is about that account's own venue.
- If the caption is just hashtags, or an emoji, or says nothing about a subject, set confident to false. Guessing from a username or a hashtag soup is not an answer.
- Captions are often cut off mid-sentence because of how they were fetched. Use what is there; do not try to complete it.

When the text comes from a web page rather than a post it may begin with the page's own title and carry "Date:" and "Venue:" lines lifted from the page's structured data. Then:
- The title line is the thing. A ticketing or venue page is named after what is on: "Hamlet | Young Vic" is an event titled "Hamlet", not "Young Vic".
- Keep the date as the page states it. Put it in the note if it is the only place it fits. Never convert, complete or guess at a date — a wrong date on a show is worse than no date.
- For an event, searchHint is the venue plus its city, so the place can be found on a map.
- A page selling many things at once — a listings page, a venue's what's-on index, a shop category — is not one recommendation. Set confident to false.`;

// Sept 21, security review — see extract-recipe-photo's note. verify_jwt admits
// any valid JWT for this project, including the public anon key that ships in
// the app binary. The signed role claim is what separates a signed-in person
// from anyone who read the key out of the bundle.
function callerRole(req: Request): string | null {
  const header = req.headers.get("authorization") ?? "";
  const token = header.replace(/^[Bb]earer\s+/, "");
  const payload = token.split(".")[1];
  if (!payload) return null;
  try {
    const json = atob(payload.replace(/-/g, "+").replace(/_/g, "/"));
    return (JSON.parse(json) as { role?: string }).role ?? null;
  } catch {
    return null;
  }
}

/// TikTok and Instagram have their own readers, because each needs a trick to
/// get at its caption. Anything else public is read as a web page.
///
/// Dec 27 — "the search at the moment is not working [for events]. Perhaps make
/// it possible to copy and paste the link in, and then the app can parse out the
/// right information." Events are the case search cannot answer: Google Places
/// replies to an event query with the venue, so a play at the Young Vic is the
/// Young Vic. The page for that play, on the other hand, states the thing
/// plainly, and most ticketing and venue pages carry schema.org Event JSON-LD
/// with the name, the date and the venue already structured.
///
/// SECURITY, and the reason this is not simply an allowlist deletion. The note
/// this replaces was right: a URL is about to be fetched server-side, so an
/// open redirect or an internal address arriving here would be this function
/// fetching it on the caller's behalf. The allowlist WAS the whole defence, so
/// opening it up means putting a real one in its place rather than none —
/// assertPubliclyRoutable below, applied to the URL and again to every redirect
/// it follows. A hostname is not trusted because it looks public: it is
/// resolved, and the addresses behind it are checked.
type Platform = "tiktok" | "instagram" | "web";

function platformOf(raw: string): { platform: Platform; url: URL } | null {
  let url: URL;
  try {
    url = new URL(raw.trim());
  } catch {
    return null;
  }
  if (url.protocol !== "https:") return null;
  const host = url.hostname.toLowerCase().replace(/^www\./, "");
  if (host === "tiktok.com" || host.endsWith(".tiktok.com")) return { platform: "tiktok", url };
  if (host === "instagram.com" || host.endsWith(".instagram.com")) {
    return { platform: "instagram", url };
  }
  if (!host.includes(".")) return null;
  return { platform: "web", url };
}

/// Addresses no page worth reading lives at, and several that are actively
/// dangerous to fetch from inside a hosted runtime: loopback, the link-local
/// range that carries cloud instance metadata, and the private ranges.
function isPrivateAddress(ip: string): boolean {
  const v4 = ip.match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/);
  if (v4) {
    const [a, b] = [Number(v4[1]), Number(v4[2])];
    if (a === 10 || a === 127 || a === 0) return true;
    if (a === 169 && b === 254) return true;            // metadata, incl. 169.254.169.254
    if (a === 172 && b >= 16 && b <= 31) return true;
    if (a === 192 && b === 168) return true;
    if (a === 100 && b >= 64 && b <= 127) return true;  // carrier-grade NAT
    if (a >= 224) return true;                           // multicast and reserved
    return false;
  }
  const v6 = ip.toLowerCase();
  if (v6 === "::1" || v6 === "::") return true;
  if (v6.startsWith("fe80:") || v6.startsWith("fc") || v6.startsWith("fd")) return true;
  // An IPv4 address wearing an IPv6 coat.
  const mapped = v6.match(/^::ffff:(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})$/);
  if (mapped) return isPrivateAddress(mapped[1]);
  return false;
}

/// Throws unless this URL names a host that resolves only to public addresses.
///
/// Checks the literal first (an IP typed straight into the box), then the
/// names that never leave the machine, then DNS — because a public-looking
/// hostname is free to resolve to 127.0.0.1, and that is the whole trick.
/// Where DNS cannot be consulted the fetch is refused rather than allowed: a
/// check that fails open is not a check.
async function assertPubliclyRoutable(url: URL): Promise<void> {
  const host = url.hostname.toLowerCase().replace(/^\[|\]$/g, "");

  if (isPrivateAddress(host)) throw new Error("not a public address");
  if (
    host === "localhost" || host.endsWith(".localhost") || host.endsWith(".local") ||
    host.endsWith(".internal") || host.endsWith(".home.arpa") || host.endsWith(".onion")
  ) {
    throw new Error("not a public host");
  }
  // A bare IP literal that got past isPrivateAddress is public, and there is
  // nothing to resolve.
  if (/^\d{1,3}(\.\d{1,3}){3}$/.test(host) || host.includes(":")) return;

  const records: string[] = [];
  for (const type of ["A", "AAAA"] as const) {
    try {
      records.push(...await Deno.resolveDns(host, type));
    } catch {
      // No record of this type is normal; a host with neither is caught below.
    }
  }
  if (records.length === 0) throw new Error("host does not resolve");
  for (const ip of records) {
    if (isPrivateAddress(ip)) throw new Error("resolves to a private address");
  }
}

/// Fetches a public page, following redirects by hand so each hop is checked
/// the same way the first one was — an allowed host redirecting to an internal
/// address is the ordinary way this kind of guard is got around.
///
/// Caps: three hops, ten seconds, and a megabyte of HTML, which is far more
/// than the <head> any of this reads from.
async function fetchPublicPage(start: URL): Promise<string | null> {
  let url = start;
  for (let hop = 0; hop <= 3; hop++) {
    await assertPubliclyRoutable(url);
    const res = await fetch(url.toString(), {
      redirect: "manual",
      signal: AbortSignal.timeout(10_000),
      headers: {
        // A generic reader. Nothing about the person asking goes to a site
        // they pasted a link to.
        "User-Agent": "Mozilla/5.0 (compatible; RexLinkReader/1.0; +https://find-rex.com)",
        "Accept": "text/html,application/xhtml+xml",
        "Accept-Language": "en",
      },
    });
    if (res.status >= 300 && res.status < 400) {
      const next = res.headers.get("location");
      if (!next) return null;
      url = new URL(next, url);
      if (url.protocol !== "https:") throw new Error("redirected off https");
      continue;
    }
    if (!res.ok) return null;
    const type = res.headers.get("content-type") ?? "";
    if (!type.includes("html") && !type.includes("xml")) return null;
    const buf = new Uint8Array(await res.arrayBuffer());
    return new TextDecoder().decode(buf.slice(0, 1_000_000));
  }
  return null;
}

function decodeEntities(s: string): string {
  return s
    .replace(/&#x([0-9a-fA-F]+);/g, (_, h) => String.fromCodePoint(parseInt(h, 16)))
    .replace(/&#(\d+);/g, (_, d) => String.fromCodePoint(parseInt(d, 10)))
    .replace(/&quot;/g, '"')
    .replace(/&#039;/g, "'")
    .replace(/&apos;/g, "'")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&amp;/g, "&");
}

function metaContent(html: string, property: string): string | null {
  const pattern = new RegExp(
    `<meta[^>]+(?:property|name)=["']${property}["'][^>]*content=["']([^"']*)["']`,
    "i",
  );
  const alternate = new RegExp(
    `<meta[^>]+content=["']([^"']*)["'][^>]*(?:property|name)=["']${property}["']`,
    "i",
  );
  const found = html.match(pattern) ?? html.match(alternate);
  return found ? decodeEntities(found[1]) : null;
}

interface PostText {
  caption: string;
  author: string | null;
  thumbnail: string | null;
  /// Instagram's og:description stops at 400 characters. At exactly that
  /// length the caption has almost certainly been cut, and a recipe method is
  /// the most likely thing to be cut in half.
  truncated: boolean;
}

async function readTikTok(url: URL): Promise<PostText | null> {
  const endpoint = `https://www.tiktok.com/oembed?url=${encodeURIComponent(url.toString())}`;
  const res = await fetch(endpoint, { headers: { Accept: "application/json" } });
  if (!res.ok) return null;
  const json = await res.json().catch(() => null) as
    | { title?: string; author_name?: string; thumbnail_url?: string }
    | null;
  if (!json?.title) return null;
  return {
    caption: json.title,
    author: json.author_name ?? null,
    thumbnail: json.thumbnail_url ?? null,
    truncated: false,
  };
}

async function readInstagram(url: URL): Promise<PostText | null> {
  // Their own oEmbed first when a token exists — it returns the whole caption
  // rather than the 400-character og: version.
  const token = Deno.env.get("INSTAGRAM_OEMBED_TOKEN");
  if (token) {
    const endpoint = `https://graph.facebook.com/v18.0/instagram_oembed?url=${
      encodeURIComponent(url.toString())
    }&access_token=${encodeURIComponent(token)}&fields=title,author_name,thumbnail_url`;
    const res = await fetch(endpoint);
    if (res.ok) {
      const json = await res.json().catch(() => null) as
        | { title?: string; author_name?: string; thumbnail_url?: string }
        | null;
      if (json?.title) {
        return {
          caption: json.title,
          author: json.author_name ?? null,
          thumbnail: json.thumbnail_url ?? null,
          truncated: false,
        };
      }
    }
  }

  const res = await fetch(url.toString(), {
    headers: {
      // Instagram serves og: tags to a crawler and an app shell with none to a
      // browser. Identifying as what we are — something reading link metadata
      // — is what gets the caption.
      "User-Agent": "facebookexternalhit/1.1",
      "Accept-Language": "en",
    },
  });
  if (!res.ok) return null;
  const html = await res.text();
  const description = metaContent(html, "og:description");
  if (!description) return null;

  // "83 likes, 26 comments - ingaconarte on March 29, 2026: "the caption"."
  const quoted = description.match(/:\s*"([\s\S]*)"\s*\.?\s*$/);
  const caption = quoted ? quoted[1] : description;
  const author = description.match(/-\s*([A-Za-z0-9._]+)\s+on\s/)?.[1] ?? null;

  return {
    caption,
    author,
    thumbnail: metaContent(html, "og:image"),
    truncated: description.length >= 400,
  };
}

/// Reads a public web page into the same PostText the two platform readers
/// return, so everything downstream is unchanged.
///
/// JSON-LD first. A ticketing or venue page almost always carries a
/// schema.org Event — name, startDate, location — and that is the thing
/// itself rather than a description of the page about it. og: tags are the
/// fallback, and a page with neither returns null, which the caller already
/// turns into "couldn't read anything from that".
///
/// The date and venue are folded into the caption text rather than returned
/// separately: the model downstream reads a caption, and "Playing at the
/// Young Vic on 14 March 2027" is a sentence it already knows how to use.
async function readWebPage(url: URL): Promise<PostText | null> {
  const html = await fetchPublicPage(url);
  if (!html) return null;

  const event = findEventJsonLd(html);
  const title = event?.name ?? metaContent(html, "og:title") ?? titleTag(html);
  const description = event?.description ?? metaContent(html, "og:description") ??
    metaContent(html, "description");
  const thumbnail = event?.image ?? metaContent(html, "og:image");
  const site = metaContent(html, "og:site_name");

  if (!title && !description) return null;

  const lines: string[] = [];
  if (title) lines.push(title);
  if (event?.startDate) lines.push(`Date: ${event.startDate}`);
  if (event?.location) lines.push(`Venue: ${event.location}`);
  if (description && description !== title) lines.push(description);

  return {
    caption: lines.join("\n"),
    author: site ?? url.hostname.replace(/^www\./, ""),
    thumbnail: thumbnail ?? null,
    truncated: false,
  };
}

function titleTag(html: string): string | null {
  const m = html.match(/<title[^>]*>([\s\S]*?)<\/title>/i);
  return m ? decodeEntities(m[1].trim()) : null;
}

interface EventLd {
  name?: string;
  description?: string;
  startDate?: string;
  location?: string;
  image?: string;
}

/// Pulls the first schema.org Event out of the page's JSON-LD blocks.
///
/// Deliberately forgiving about shape, because real pages are: @graph arrays,
/// bare arrays, @type as a string or a list, location as a string or a Place
/// with an address, image as a string or a list. Anything it cannot read it
/// skips rather than throwing — a malformed block on a page is normal and is
/// not a reason to fail the whole read.
function findEventJsonLd(html: string): EventLd | null {
  const blocks = html.matchAll(
    /<script[^>]+type=["']application\/ld\+json["'][^>]*>([\s\S]*?)<\/script>/gi,
  );
  for (const block of blocks) {
    let parsed: unknown;
    try {
      parsed = JSON.parse(block[1].trim());
    } catch {
      continue;
    }
    const queue: unknown[] = [parsed];
    while (queue.length) {
      const node = queue.shift();
      if (Array.isArray(node)) {
        queue.push(...node);
        continue;
      }
      if (!node || typeof node !== "object") continue;
      const o = node as Record<string, unknown>;
      if (Array.isArray(o["@graph"])) queue.push(...(o["@graph"] as unknown[]));

      const types = Array.isArray(o["@type"]) ? o["@type"] : [o["@type"]];
      const isEvent = types.some(
        (t) => typeof t === "string" && t.toLowerCase().includes("event"),
      );
      if (!isEvent) continue;

      const text = (v: unknown): string | undefined =>
        typeof v === "string" && v.trim() ? v.trim() : undefined;

      let location: string | undefined;
      const loc = o.location;
      if (typeof loc === "string") location = text(loc);
      else if (loc && typeof loc === "object") {
        const l = loc as Record<string, unknown>;
        const addr = l.address;
        const addrText = typeof addr === "string"
          ? addr
          : addr && typeof addr === "object"
          ? [
            (addr as Record<string, unknown>).streetAddress,
            (addr as Record<string, unknown>).addressLocality,
          ].filter((x) => typeof x === "string").join(", ")
          : "";
        location = [text(l.name), addrText].filter(Boolean).join(", ") || undefined;
      }

      const img = Array.isArray(o.image) ? o.image[0] : o.image;
      const imgText = typeof img === "string"
        ? img
        : img && typeof img === "object"
        ? text((img as Record<string, unknown>).url)
        : undefined;

      return {
        name: text(o.name),
        description: text(o.description),
        startDate: text(o.startDate),
        location,
        image: imgText,
      };
    }
  }
  return null;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "POST only" }), { status: 405 });
  }
  if (callerRole(req) !== "authenticated") {
    return new Response(JSON.stringify({ error: "Not allowed" }), {
      status: 403,
      headers: { "Content-Type": "application/json" },
    });
  }

  let body: { url?: string };
  try {
    body = await req.json();
  } catch {
    return new Response(JSON.stringify({ error: "Invalid JSON body" }), { status: 400 });
  }

  const target = platformOf(body.url ?? "");
  if (!target) {
    return new Response(
      JSON.stringify({ error: "That doesn't look like a link." }),
      { status: 400, headers: { "Content-Type": "application/json" } },
    );
  }

  let post: PostText | null = null;
  try {
    post = target.platform === "tiktok"
      ? await readTikTok(target.url)
      : target.platform === "instagram"
      ? await readInstagram(target.url)
      : await readWebPage(target.url);
  } catch {
    // Includes assertPubliclyRoutable refusing the host. The caller is told
    // the page could not be read and not which check stopped it: whether an
    // address is internal is not something this should confirm.
    post = null;
  }

  if (!post || !post.caption.trim()) {
    // Dec 27 — a web page that cannot be read is usually a different problem
    // from a post that cannot be read, and saying "it may be private or
    // deleted" about a theatre's what's-on page is simply wrong.
    //
    // Tested on the day this was written: youngvic.org and seetickets.com both
    // answer 403 to a server-side fetch, with a crawler user-agent and with a
    // browser's alike — so it is bot protection and not something a header
    // fixes. dice.fm answers normally. Nothing here can change that, so the
    // message says what happened and points at the way round it.
    return new Response(
      JSON.stringify({
        error: target.platform === "web"
          ? "That site wouldn't let Rex read the page. Some ticketing and venue sites block this. You can still add it by hand."
          : "Couldn't read anything from that post — it may be private, deleted, or have no caption.",
      }),
      { status: 422, headers: { "Content-Type": "application/json" } },
    );
  }

  const key = Deno.env.get("ANTHROPIC_API_KEY");
  if (!key) {
    return new Response(JSON.stringify({ error: "ANTHROPIC_API_KEY not configured" }), {
      status: 500,
    });
  }

  const res = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-api-key": key,
      "anthropic-version": "2023-06-01",
    },
    body: JSON.stringify({
      model: "claude-haiku-4-5-20251001",
      max_tokens: 2048,
      system: PROMPT,
      messages: [
        {
          role: "user",
          content: [
            {
              type: "text",
              text: [
                `Platform: ${target.platform}`,
                post.author ? `Posted by: ${post.author}` : null,
                post.truncated ? "NOTE: this caption was cut off at 400 characters." : null,
                "",
                "Caption:",
                post.caption.slice(0, 8000),
              ].filter(Boolean).join("\n"),
            },
          ],
        },
      ],
      tools: [EXTRACT_TOOL],
      tool_choice: { type: "tool", name: "extract_rex" },
    }),
  });

  if (!res.ok) {
    const errBody = await res.text();
    return new Response(
      JSON.stringify({ error: `Couldn't read that post [${res.status}]: ${errBody.slice(0, 300)}` }),
      { status: 502, headers: { "Content-Type": "application/json" } },
    );
  }

  const json = await res.json();
  const toolUse = json.content?.find(
    (b: { type: string; name?: string }) => b.type === "tool_use" && b.name === "extract_rex",
  );
  const input = toolUse?.input ?? {};

  if (input.confident === false) {
    return new Response(
      JSON.stringify({
        error: "That post's caption doesn't say enough to work out what it's recommending.",
      }),
      { status: 422, headers: { "Content-Type": "application/json" } },
    );
  }

  return new Response(
    JSON.stringify({
      category: typeof input.category === "string" ? input.category : "other",
      title: typeof input.title === "string" ? input.title : "",
      recipeText: typeof input.recipeText === "string" ? input.recipeText : null,
      note: typeof input.note === "string" ? input.note : null,
      searchHint: typeof input.searchHint === "string" ? input.searchHint : null,
      thumbnail: post.thumbnail,
      author: post.author,
      sourceUrl: target.url.toString(),
      truncated: post.truncated,
    }),
    { headers: { "Content-Type": "application/json" } },
  );
});
