// #21 — photo-to-recipe import. Same reasoning as extract-recommendations
// (see that function's header comment): the native app has no server of
// its own to hold ANTHROPIC_API_KEY, so the one step that needs it lives
// here. Everything else (uploading the photo to storage, creating the
// item/recommendation) happens directly from the app via ordinary
// authenticated REST calls, same as the rest of the native app.
//
// Deliberately returns transcribed recipe TEXT, not structured
// ingredients/method arrays — RexRecipe.parse() in the native app (and
// src/lib/recipe.ts on the web) already splits free text into ingredients
// and method with a local heuristic parser, used today for "paste whole
// recipe". Reusing that instead of asking the model for structured output
// keeps this function simple and keeps photo-import and paste-import
// behaving identically once the text exists.

import { resolveCaller, withinBudget, overBudget, recordUse } from "../_shared/ai-budget.ts";
import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const TRANSCRIBE_TOOL = {
  name: "transcribe_recipe",
  description: "Return the recipe transcribed from the photo.",
  input_schema: {
    type: "object",
    required: ["text"],
    properties: {
      title: {
        type: ["string", "null"],
        description: "The recipe's name/title, if visible in the photo. Null if not shown.",
      },
      text: {
        type: "string",
        description:
          "The recipe transcribed as plain text, ingredients then method, one item per line, headings kept if present (e.g. 'Ingredients' / 'Method'). Transcribe exactly what's written - don't invent quantities or steps that aren't in the photo.",
      },
    },
  },
} as const;

const PROMPT = `You transcribe recipes from photos - cookbook pages, handwritten cards, screenshots of a recipe site or app, whatever's in the image.

You may be given more than one photo. When you are, they are consecutive pages of ONE recipe - typically a cookbook spread with the ingredients on the first page and the method on the second. Transcribe them as a single recipe in the order given. Where something appears on both pages, such as a running title, write it once.

Read the photo and transcribe the recipe faithfully: the title if one is visible, then the ingredients list, then the method/steps, in that order. Keep quantities exactly as written. If the photo isn't a recipe, or nothing is legible, return an empty text field rather than guessing.`;


// Sept 21, security review — the comment this replaces said that reaching the
// handler meant the caller held a valid session. It didn't. Supabase's
// verify_jwt accepts ANY valid JWT for this project, and that includes the
// public anon key, which ships inside the app binary and sits in the website's
// source. So this function was callable by anyone who looked.
//
// The role claim is what actually distinguishes them. It is signed by Supabase
// and can't be edited without the JWT secret, so reading it without verifying
// the signature is safe HERE — the runtime has already checked the signature;
// all that's left is to look at who it says this is.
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

// Oct 16 — the ceilings. Base64 is about 4/3 of the bytes it encodes, so
/// A cookbook spread is two pages. More than that is a different recipe.
const MAX_PAGES = 2;

// 8 MB of base64 is roughly a 6 MB photograph.
const DAILY_PHOTO_LIMIT = 30;
const MAX_IMAGE_BASE64 = 8 * 1024 * 1024;

function rejectUnlessAuthenticated(req: Request): Response | null {
  if (callerRole(req) === "authenticated") return null;
  return new Response(JSON.stringify({ error: "Not allowed" }), {
    status: 403,
    headers: { "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "POST only" }), { status: 405 });
  }

  // Oct 16, security review (F21) — see extract-recommendations for why the
  // role claim alone was not enough. Resolving the caller also gives us
  // somebody to meter.
  const caller = await resolveCaller(req);
  if (!caller) {
    return new Response(JSON.stringify({ error: "Not signed in." }), {
      status: 401,
      headers: { "Content-Type": "application/json" },
    });
  }
  if (!(await withinBudget(caller, "extract-recipe-photo", DAILY_PHOTO_LIMIT))) {
    return overBudget("That's a lot of recipe photos for one day. Try again tomorrow.");
  }

  let body: {
    imageBase64?: string;
    mediaType?: string;
    // Dec 27 - "lots of recipes are on two pages so might be ideal to be
    // able to upload two photos" (Kathryn). A cookbook spread is the
    // ordinary case: ingredients on the left page, method on the right.
    // Photographed one at a time they became two half-recipes, and the
    // half with the method had no ingredients to cook from.
    //
    // imageBase64 is still read, and still first, because a build already
    // on a phone sends only that and will go on sending only that for as
    // long as it is installed.
    images?: Array<{ base64?: string; mediaType?: string }>;
  };
  try {
    body = await req.json();
  } catch {
    return new Response(JSON.stringify({ error: "Invalid JSON body" }), { status: 400 });
  }

  const pages = (body.imageBase64
    ? [{ base64: body.imageBase64, mediaType: body.mediaType }]
    : (body.images ?? []))
    .map((p) => ({ base64: p.base64 ?? "", mediaType: p.mediaType || "image/jpeg" }))
    .filter((p) => p.base64 !== "");

  if (pages.length === 0) {
    return new Response(
      JSON.stringify({ error: "imageBase64 or images is required" }),
      { status: 400, headers: { "Content-Type": "application/json" } },
    );
  }
  // Two is the spread. Three is a different recipe, or the same one sent
  // twice, and either way the budget below counts this as one call however
  // many pictures arrive - so the count is capped here rather than trusted.
  if (pages.length > MAX_PAGES) {
    return new Response(
      JSON.stringify({ error: `Up to ${MAX_PAGES} photos of one recipe.` }),
      { status: 400, headers: { "Content-Type": "application/json" } },
    );
  }
  // There was no size cap at all, so an arbitrarily large base64 blob went
  // straight to the model. A photograph of a recipe page is comfortably under
  // this; anything larger is a mistake or an attempt.
  if (pages.some((p) => p.base64.length > MAX_IMAGE_BASE64)) {
    return new Response(
      JSON.stringify({ error: "That image is too large. Try a smaller photo." }),
      { status: 413, headers: { "Content-Type": "application/json" } },
    );
  }

  const key = Deno.env.get("ANTHROPIC_API_KEY");
  if (!key) {
    return new Response(JSON.stringify({ error: "ANTHROPIC_API_KEY not configured" }), { status: 500 });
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
            // Each page labelled before its picture. Unlabelled, two
            // images of a spread read as two recipes, and the model
            // transcribed the left page twice as often as it joined them.
            ...pages.flatMap((p, i) => ([
              {
                type: "text",
                text: pages.length > 1 ? `Page ${i + 1} of ${pages.length}:` : "",
              },
              { type: "image", source: { type: "base64", media_type: p.mediaType, data: p.base64 } },
            ])).filter((b) => b.type !== "text" || b.text !== ""),
            {
              type: "text",
              text: pages.length > 1
                ? `These ${pages.length} photos are consecutive pages of ONE recipe. Transcribe them as a single recipe, in page order. Do not repeat anything that appears on both pages, and do not return two recipes.`
                : "Transcribe this recipe.",
            },
          ],
        },
      ],
      tools: [TRANSCRIBE_TOOL],
      tool_choice: { type: "tool", name: "transcribe_recipe" },
    }),
  });

  if (!res.ok) {
    const errBody = await res.text();
    return new Response(
      JSON.stringify({ error: `Recipe transcription failed [${res.status}]: ${errBody.slice(0, 300)}` }),
      { status: 502 },
    );
  }

  const json = await res.json();
  const toolUse = json.content?.find(
    (b: { type: string; name?: string }) => b.type === "tool_use" && b.name === "transcribe_recipe",
  );
  const title = typeof toolUse?.input?.title === "string" ? toolUse.input.title : null;
  const text = typeof toolUse?.input?.text === "string" ? toolUse.input.text : "";

  await recordUse(caller, "extract-recipe-photo");

  return new Response(JSON.stringify({ title, text }), {
    headers: { "Content-Type": "application/json" },
  });
});
