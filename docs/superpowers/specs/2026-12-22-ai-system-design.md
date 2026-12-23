# AI system — design (22 Dec 2026)

## Why
The AI screens exist (Figma 2.27–2.41, 3.54/3.55, 3.84–3.87, 5.14–5.16, 7.60–7.64; code in
`ui/lib/features/ai/ai.dart`, `reader/reader_ai.dart`, `browse/for_you.dart`) but every action ends at
"isn't set up yet". Make them work, with the reader's own key, so Kothagolp users keep the AI they have.

## Goals (in build order, each phone-tested before the next)
1. **Provider client + AI Picks** (For You 5.14–5.16).
2. **Recap**: novel sheet (2.27, 2.33–2.35) and reader (3.55 "This chapter so far" / "Last chapter").
3. **Who's Who**: build (2.39/2.40), page (2.41), character sheet/edit (2.31/2.32), reader character cards (3.84–3.87).
4. **Images**: AI Horde (2.29, 2.36–2.38), Set as Cover / For Character / Create Again / Delete.

## Non-goals
Keyless text AI (no free proxies). AI Discovery (model suggests titles outside the candidates). Chat, translation
by AI, TasteModel. Desktop.

## Anti-goals (fails even if it "works")
- Any recap, entry or picture that uses text past `furthest_chapter_index` (fraction ≥ 0.9 counts the chapter as read).
- Rewriting an entry marked "Keep my changes" (`user_locked`).
- Sending anything while a helper is off, or AI Picks inventing novels that don't open on a source.
- Raw provider errors/JSON on screen: plain sentences only (bad key, busy, daily limit, needs credits, no answer).

## Approaches considered
- **Keyless AI Picks via AI Horde text** — free but slow and patchy; dropped once we saw Kothagolp/Xreader both use keys for text.
- **Require a key; add OpenRouter** — picked. OpenRouter's `openrouter/free` and Gemini's free key both cost nothing,
  and Kothagolp's key is an OpenRouter key.
- **Calls in Dart vs Rust** — Rust: recap/Who's Who are long jobs over stored chapter text that must survive leaving
  the screen (same as downloads). Dart only unseals the key and passes it per call.

## Design
**Providers.** Gemini, OpenAI, Claude, Ollama (existing Add a Provider 7.61) + **OpenRouter** (new row in `aiServices`,
key check = `GET openrouter.ai/api/v1/models`). One active provider + model (`app_pref ai.provider`, `ai.model`).
Default model = the provider's cheapest current one (Gemini Flash-Lite, Claude Haiku, OpenAI mini, `openrouter/free`);
model picker lists what the key check returns.

**One AI Providers screen (user, 22 Dec).** More › **AI Providers** holds every AI/cloud key in one place:
Gemini, OpenRouter, OpenAI, Claude, Ollama (text), ElevenLabs (voices), AI Horde (images, free, no key). Each row
shows what it unlocks ("Text · Voices"). Add/check/remove keys only here (Add a Provider 7.61 moves here; the key
field on `CloudVoicesPage` goes). `voice.keys` migrates once into `ai.providers` (same Keystore sealing); the
Listen service (Kotlin/JNI) reads keys from `ai.providers`.
Feature pages only choose: **More › AI** = Recap · Characters · Images · AI Picks switches + "Uses: provider · model";
Voice page = Online Voices (Gemini, ElevenLabs). **Missing key → sheet** "{Service} {feature} needs your {Service}
key." with button **Add Key in AI Providers**, which opens that service's key form and returns to the feature after
saving. Figma 7.60/7.61 + Voice page to be updated.

**Rust `bt-core/src/ai.rs`.** One `complete(service, key, model, system, user, want_json) -> Result<String, AiError>`.
Three request shapes: Gemini `generateContent`, Claude `messages`, OpenAI-compatible `chat/completions`
(OpenAI, OpenRouter, Ollama `/v1`). Lenient JSON parse (strip fences), one retry on empty/cut-off answer,
OpenRouter falls back to `openrouter/free` if the chosen model is gone. `AiError` → the plain sentences above.

**Storage** (new tables, names from spec §6): `ai_summaries(book_id, chapter_index, text, model, created_at)`,
`lore_entities(book_id, name, kind, role, aka_json, about, since, relations_json, user_locked)`,
`ai_images(id, book_id, path, title, caption, style, subject)`. Images saved under the app files dir.
`AiBook.of(bookId)` reads these (Dart shape unchanged).

**Jobs.** Recap and Who's Who share one pass: chapters not yet summarised, up to the bound, in batches of ~5 per call;
each call returns per-chapter summaries + entities seen. Progress = done/total like downloads (2.34/2.40 `AiJob`).
Chapters without stored text are fetched through the source first (as the reader does). Story-so-far = one call over
stored summaries. Reader "This chapter so far" = one call over the current chapter's text up to the reading offset
(not stored). Entity merge: by name or aka, case-folded; `since` = first chapter; locked entries skipped.

**Read as you go (user, 23 Dec).** Recap and Who's Who start after 5 chapters read (`lore.rs MIN_READ`; a shorter
novel needs all its chapters): fewer gives thin, misleading results, so the screens say "Read N more chapters first"
and nothing is sent. "This chapter so far" has no minimum. Only chapters already read are ever summarised. The first build (the reader's tap)
covers the latest 30 read (`lore.rs WINDOW`); "Read Earlier Chapters" adds the rest. After that, every 5 chapters
finished triggers one background request (`aiCatchUp`, reader), never before a first build, 30-minute pause after a
failure. Each chapter's summary is stored once and never sent again.

**Graph-style data, no graph screen (user, 23 Dec).** `lore_mentions(entry_id, chapter)` links names to the chapters
they appear in. From those links, on the phone and without AI: first and last seen, "Appears in 3, 7, 12–15", and
"Appears with" (entries sharing the most chapters). The AI no longer writes relationships. Each building call gets the
40 most recently seen names with their description so far, so descriptions grow without resending old chapters.

**AI Picks.** Port Kothagolp's rerank: profile (titles + genres of novels read, Your Taste likes/avoids, hidden) +
up to 40 candidates For You already fetched → model returns 8 `{id, reason}`; ids not in the list are dropped.
Cached in `foryou.cache` beside the rows; rebuilt with For You; 60 s cooldown after a failure.

**Images.** AI Horde anonymous (`0000000000`), Xreader's flow: `POST /v2/generate/async` → poll `check/{id}` →
`status/{id}`, 512×512, one retry on a censored result, 10-minute deadline. Prompt = style + entry/scene text.

**Privacy copy** (7.60): Recap/Who's Who send the text of chapters you've read to your provider; AI Picks sends titles and
genres; Images send only the prompt to AI Horde.

**Figma deviation (Claude's call):** AI Picks sheet "Your Own Key · Optional" → "Provider · Gemini/OpenRouter…",
since a key is needed; "It's free" stays true with a free key. Update Figma 5.14 to match.

## Testing
Rust unit tests with canned provider bodies: request shapes, JSON parse, error mapping, entity merge, spoiler bound.
One phone integration test per phase against a real provider — the user adds their own key in Settings on the phone
(Claude never types it).

## Left to the builder
Exact prompts and JSON schemas, batch size tuning, model default ids at build time, Horde style presets.
