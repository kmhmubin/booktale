# AI Phase 1 — Provider Client, One AI Page, AI Picks — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** All AI/cloud keys live on one More › AI Providers screen; AI Picks on For You returns real picks from the user's own provider.

**Architecture:** Rust `bt-core/src/ai.rs` builds/parses provider requests (pure, unit-tested) and sends them with the
existing blocking reqwest client; `bt-ffi/src/api/ai.rs` exposes `ai_models` and `ai_picks`. Dart keeps key sealing
(`settings_extras.dart`), adds active provider/model prefs, the unified AI page, and the For You AI row.

**Tech Stack:** Rust (reqwest blocking, serde_json), flutter_rust_bridge 2.13 (`mise run gen`), Flutter 3.50.

**Spec:** `docs/superpowers/specs/2026-12-22-ai-system-design.md`

## Global Constraints
- Providers: `gemini`, `openai`, `claude`, `ollama`, `openrouter` (new). Kothagolp's key is an OpenRouter key.
- Default models: gemini `gemini-flash-lite-latest`, claude `claude-haiku-5-5`, openrouter `openrouter/free`,
  openai = first id from its model list containing `mini` (verify at build time), ollama = first listed model.
- Prefs: `ai.providers` (sealed keys, existing), `ai.provider` (active service id), `ai.model.<service>`, `ai.picks`.
- Never show raw provider errors/JSON. Error copy (exact):
  - BadKey: `That key didn’t work. Check it in Settings › AI.`
  - Busy: `The AI is busy right now. Try again in a minute.`
  - DailyLimit: `You’ve used today’s free AI allowance. It resets tomorrow.`
  - NeedsCredits: `This model needs credits on your account. Pick a free model in Settings › AI.`
  - ModelGone: `That model isn’t available any more. Pick another in Settings › AI.`
  - NoAnswer: `The AI didn’t answer. Check your connection and try again.`
- AI Picks only returns candidates For You already fetched (ids not in the list are dropped).
- Nothing is sent while `ai.picks` is off. Claude never types the user's real key; phone tests use a local fake server.
- Phone-only testing (arm64 `flutter drive`); reinstall the debug APK after test runs. No commits unless the user asks.
- One key store: `ai.providers` holds text AND voice keys (gemini, openrouter, openai, claude, ollama, elevenlabs); `voice.keys` migrated once, then unused.
- Missing-key sheet copy: title `{Service} {feature} need your {Service} key`, body `Keys live in AI Providers, so you add each one once.`, button `Add Key in AI Providers`.
- Out of phase 1: recap/Who's Who/images.

## Review Focus
- Model answers wrapped in ```json fences or with prose around the JSON → still parsed (Task 1 test `lenient_json`).
- Model returns an id not in the candidates, or the same id twice → dropped / deduped (Task 2 test `picks_drop_unknown`).
- Fewer than 8 candidates (new library, one source) → no AI call, row says it needs more picks first (Task 4 test step).
- Ollama address typed without `http://` or with a trailing slash → still works (Task 1 test `ollama_base`).
- Provider key sealed on another phone (`aiKey` returns null) → shown as not set up, not a crash (Task 3 test step).
- Listening with an ElevenLabs/Gemini voice after the key move → still speaks with the migrated key (Task 4 test step).

---

### Task 1: Rust provider client

**Files:**
- Create: `crates/bt-core/src/ai.rs` (+ `pub mod ai;` in `crates/bt-core/src/lib.rs`)

**Interfaces:**
- Produces:
  - `pub enum AiError { BadKey, Busy, DailyLimit, NeedsCredits, ModelGone, NoAnswer }` with `Display` = the exact copy above.
  - `pub struct AiCall<'a> { pub service: &'a str, pub key: &'a str, pub model: &'a str, pub system: &'a str, pub user: &'a str, pub json: bool }`
  - `pub struct Req { pub url: String, pub headers: Vec<(String, String)>, pub body: serde_json::Value }`
  - `pub fn request(c: &AiCall) -> Req`
  - `pub fn parse(service: &str, status: u16, body: &str) -> Result<String, AiError>`
  - `pub fn json_text(text: &str) -> Option<serde_json::Value>` (lenient)
  - `pub fn complete(c: &AiCall) -> Result<String, AiError>`
  - `pub fn models(service: &str, key: &str) -> Result<Vec<String>, AiError>`

Request shapes (the decisions):
- gemini: `POST https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent`, header `x-goog-api-key`;
  body `{systemInstruction:{parts:[{text:system}]}, contents:[{role:"user",parts:[{text:user}]}]}` + `generationConfig.responseMimeType:"application/json"` when `json`. Answer = concat of `candidates[0].content.parts[].text`.
- claude: `POST https://api.anthropic.com/v1/messages`, headers `x-api-key`, `anthropic-version: 2023-06-01`; body `{model, max_tokens:4096, system, messages:[{role:"user",content:user}]}`. Answer = concat `content[]` where `type=="text"`.
- openai / openrouter / ollama (OpenAI-compatible): base `https://api.openai.com/v1`, `https://openrouter.ai/api/v1`, `{ollama address}/v1`;
  `POST {base}/chat/completions`, `authorization: Bearer {key}` (not for ollama); openrouter also `HTTP-Referer: https://github.com/kmhmubin/booktale`, `X-Title: Booktale`;
  body `{model, messages:[{role:"system",...},{role:"user",...}]}` + `response_format:{type:"json_object"}` when `json` (not for ollama). Answer = `choices[0].message.content`.
- Ollama base: prefix `http://` when no `://`, strip trailing `/`.
- Status mapping: 401/403 → BadKey; 402 → NeedsCredits; 404 → ModelGone; 429 with body containing `day` or `PerDay` → DailyLimit, else 429/503/529 → Busy; other non-2xx or empty answer → NoAnswer.
- `complete`: send via a `LazyLock` reqwest blocking client (timeout 90 s, UA `Booktale`, like `cloud_tts.rs`); network error → NoAnswer; one retry on empty answer; openrouter + ModelGone/NeedsCredits → retry once with `openrouter/free`.
- `models`: gemini `GET /v1beta/models` (strip `models/`, keep those whose `supportedGenerationMethods` has `generateContent`); claude `GET /v1/models` `data[].id`; openai/openrouter `GET {base}/models` `data[].id`; ollama `GET {base without /v1}/api/tags` `models[].name`.

- [ ] **Step 1: Write failing tests** in `ai.rs` `#[cfg(test)] mod tests`:

```rust
#[test] fn gemini_request() {
    let r = request(&AiCall { service: "gemini", key: "K", model: "m", system: "S", user: "U", json: true });
    assert!(r.url.ends_with("/v1beta/models/m:generateContent"));
    assert!(r.headers.contains(&("x-goog-api-key".into(), "K".into())));
    assert_eq!(r.body["generationConfig"]["responseMimeType"], "application/json");
}
#[test] fn ollama_base() {
    let r = request(&AiCall { service: "ollama", key: "192.168.1.5:11434/", model: "llama", system: "", user: "", json: false });
    assert_eq!(r.url, "http://192.168.1.5:11434/v1/chat/completions");
    assert!(!r.headers.iter().any(|(k, _)| k == "authorization"));
}
#[test] fn claude_parse() {
    assert_eq!(parse("claude", 200, r#"{"content":[{"type":"text","text":"hi"}]}"#).unwrap(), "hi");
}
#[test] fn errors_map() {
    assert!(matches!(parse("openai", 401, "{}"), Err(AiError::BadKey)));
    assert!(matches!(parse("gemini", 429, r#"{"error":{"message":"GenerateRequestsPerDay"}}"#), Err(AiError::DailyLimit)));
    assert!(matches!(parse("openrouter", 429, "{}"), Err(AiError::Busy)));
    assert!(matches!(parse("openrouter", 402, "{}"), Err(AiError::NeedsCredits)));
    assert!(matches!(parse("openai", 200, r#"{"choices":[{"message":{"content":""}}]}"#), Err(AiError::NoAnswer)));
}
#[test] fn lenient_json() {
    assert_eq!(json_text("Sure!\n```json\n{\"a\":1}\n```").unwrap()["a"], 1);
    assert!(json_text("no json here").is_none());
}
```

- [ ] **Step 2:** Run `cargo test -p bt-core ai::` → FAIL (module missing).
- [ ] **Step 3:** Implement the interfaces above.
- [ ] **Step 4:** Run `cargo test -p bt-core ai::` → PASS; `cargo clippy -p bt-core` clean.

### Task 2: AI Picks prompt + FFI

**Files:**
- Modify: `crates/bt-core/src/ai.rs`
- Create: `crates/bt-ffi/src/api/ai.rs` (+ `pub mod ai;` in `crates/bt-ffi/src/api/mod.rs`)
- Generated: `ui/lib/src/rust/api/ai.dart` via `mise run gen`

**Interfaces:**
- Consumes: Task 1 `AiCall`, `complete`, `json_text`, `models`.
- Produces (bt-core): `pub struct AiCandidate { pub id: String, pub title: String, pub genres: String, pub source: String }`,
  `pub struct AiChoice { pub id: String, pub reason: String }`,
  `pub fn picks_prompt(profile: &str, cands: &[AiCandidate], count: usize) -> (String, String)` (system, user),
  `pub fn parse_picks(text: &str, cands: &[AiCandidate], count: usize) -> Vec<AiChoice>`,
  `pub fn picks(service: &str, key: &str, model: &str, profile: &str, cands: &[AiCandidate]) -> Result<Vec<AiChoice>, AiError>` (count 8).
- Produces (FFI, Dart names): `aiModels({service, key}) → Future<List<String>>`, `aiPicks({service, key, model, profile, candidates: List<AiCandidate>}) → Future<List<AiChoice>>`; errors thrown as the `AiError` copy string. Mirror the structs like `CloudVoice` in `api/tts.rs`.

Prompt (port of Kothagolp `OpenRouterService.rerank`): user = profile, then candidates one per line `id | title | genres | source`, then
`Choose the {count} candidates this reader is most likely to love and finish. Prefer clear fits with their favourites; include at most one bolder pick. For each, write one specific sentence (max 20 words) on why it fits THIS reader, naming a favourite when you can. Use only ids from the list. Answer as JSON: {"picks":[{"id":"…","reason":"…"}]}`.
System = `You recommend web novels. Answer with JSON only.` Call with `json: true`.

- [ ] **Step 1: Failing test** `picks_drop_unknown`:

```rust
let c = vec![cand("1","A"), cand("2","B")];
let got = parse_picks(r#"{"picks":[{"id":"2","reason":"x"},{"id":"9","reason":"y"},{"id":"2","reason":"z"},{"id":"1","reason":"w"}]}"#, &c, 8);
assert_eq!(got.iter().map(|p| p.id.as_str()).collect::<Vec<_>>(), ["2", "1"]);
assert_eq!(got[0].reason, "x");
```
plus `picks_prompt_lists_ids`: user prompt contains `"1 | A |"` and `"Use only ids from the list"`.
- [ ] **Step 2:** `cargo test -p bt-core ai::` → FAIL.
- [ ] **Step 3:** Implement; then FFI functions (plain `pub fn`, not `sync`); run `mise run gen`.
- [ ] **Step 4:** `cargo test -p bt-core ai::` PASS; `cd ui && flutter analyze` clean.

### Task 3: Providers in Dart (OpenRouter, active provider, model)

**Files:**
- Modify: `ui/lib/features/more/settings_extras.dart` (AI providers block, ~598–760)
- Modify: `ui/lib/features/ai/ai.dart` (top: helpers)

**Interfaces:**
- Consumes: Task 2 `aiModels`.
- Produces:
  - `aiServices` gains `('openrouter', 'OpenRouter', 'Free models with a free key')`.
  - `checkAiKey(service, key)` keeps its signature (`Future<int>`), now `(await aiModels(...)).length`; error strings pass through.
  - In ai.dart: `String? get aiProvider` (pref `ai.provider`, falling back to the first saved provider),
    `Future<void> setAiProvider(String service)`, `String aiModel(String service)` (pref `ai.model.<service>` else default from Global Constraints; openai/ollama default chosen from the model list on save),
    `Future<void> setAiModel(String service, String model)`,
    `Future<({String service, String key, String model})?> aiActive()` — null when no provider or `aiKey` returns null.
  - Saving a provider in AddProviderPage makes it active when none is.

- [ ] **Step 1:** Add to `ui/integration_test/more_extras_test.dart` a test `AI: provider via local server`: start `HttpServer.bind('127.0.0.1', 0)` answering `/api/tags` with `{"models":[{"name":"tiny"}]}`; add Ollama with address `127.0.0.1:<port>` through AddProviderPage; expect toast `Ollama is working · 1 model found`, `aiProvider == 'ollama'`, `aiModel('ollama') == 'tiny'`. Then set `ai.providers` to `{"gemini":"ks1:garbage"}` + `ai.provider=gemini` and expect `await aiActive()` is null (no throw).
- [ ] **Step 2:** Run on phone: `cd ui && flutter drive --driver=test_driver/integration_test.dart --target=integration_test/more_extras_test.dart --target-platform android-arm64` (or the repo's usual drive command) → FAIL.
- [ ] **Step 3:** Implement. `unseal` failure must return null (catch PlatformException in `aiKey`).
- [ ] **Step 4:** Rerun → PASS.

### Task 4: AI Providers screen, voice keys moved, missing-key sheet

**Files:**
- Modify: `ui/lib/features/more/settings_extras.dart` (providers block → `AiProvidersPage`; `AddProviderPage` gains `elevenlabs` and an optional `service` to open straight at one)
- Modify: `ui/lib/features/listen/cloud_voices.dart` (drop `_keys`/`_saveKey`/key field; `hasCloudKey`/`cloudKey` read `aiProviders`/`aiKey`; add `migrateVoiceKeys()`)
- Modify: `ui/lib/features/listen/voice_page.dart:128-141` (section label `Online Voices`; row detail `Key saved` / `Needs a key`)
- Modify: `ui/android/app/src/main/kotlin/app/booktale/RustTts.kt:38` (read `ai.providers` only)
- Modify: `ui/lib/main.dart` (call `migrateVoiceKeys()` at start, beside `dropRemovedServices`)
- Modify: `ui/lib/features/more/more_page.dart` (new row `AI Providers`, icon `key`, opens `AiProvidersPage`)
- Test: `ui/integration_test/voice_help_test.dart`, `ui/integration_test/more_extras_test.dart`

**Interfaces:**
- Consumes: Task 3 `aiServices`, `aiProviders`, `aiKey`, `saveAiKey`, `checkAiKey`.
- Produces:
  - `aiServices` gains `('elevenlabs', 'ElevenLabs', 'Natural voices · your own key')`; `const aiUnlocks = {'gemini': 'Text · Voices', 'openrouter': 'Text', 'openai': 'Text', 'claude': 'Text', 'ollama': 'Text', 'elevenlabs': 'Voices'}`.
  - `checkAiKey('elevenlabs', key)` = count of `ttsCloudVoices(service: 'elevenlabs', key: key)`.
  - `Future<void> removeAiKey(String service)`.
  - `class AiProvidersPage` (key `ai-providers`): one row per service in `aiServices` (`Key('provider-<id>')`, detail = `aiUnlocks`, trailing `Key saved` or `Add key`; tap → `AddProviderPage(service: id)`; saved rows have Remove Key in the form), then a row `AI Horde` · `Images · free, no key`; note `Keys stay on this device, sealed by Android. Each feature picks which one to use.`
  - `Future<bool> needKey(BuildContext context, String service, String feature)` in settings_extras.dart: returns true when a key exists; otherwise shows the missing-key sheet, opens `AddProviderPage(service:)` on the button, returns whether a key exists afterwards.
  - `Future<void> migrateVoiceKeys()`: copies each `voice.keys` entry into `ai.providers` when absent (values already `ks1:` sealed, copy as is), then deletes `voice.keys`.
  - `CloudVoicesPage`: no key → calls `needKey(context, service, 'voices')` and pops if still none; Remove Key row removed (lives on the providers screen).

- [ ] **Step 1:** Tests. In `voice_help_test.dart`: set `voice.keys={"elevenlabs":"ks1:x"}`, run `migrateVoiceKeys()`, expect `aiProviders()['elevenlabs']=='ks1:x'` and `appPref('voice.keys')` null; clear keys, tap `voice-cloud-elevenlabs` → expect text `ElevenLabs voices need your ElevenLabs key` and button `Add Key in AI Providers` → expect `AddProviderPage` with ElevenLabs selected. Update line 114's expectation to `ai.providers`. In `tts_stress_test.dart:121` set the key in `ai.providers` instead. In `more_extras_test.dart`: More › `AI Providers` lists `Gemini · Text · Voices` and `AI Horde`.
- [ ] **Step 2:** Drive both on phone → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Drive `voice_help_test.dart`, `more_extras_test.dart`, `tts_stress_test.dart` → PASS (tts_stress Bengali cases already fail — compare against before). Manual on phone: with a Gemini voice selected before upgrade, Listen still speaks after migration.

### Task 5: One AI features page + For You AI Picks

**Files:**
- Modify: `ui/lib/features/ai/ai.dart` (`AiHelpersPage` → `AiPage`, `AiProblem`)
- Modify: `ui/lib/features/more/more_page.dart:356` (row label `AI`, opens `AiPage`)
- Modify: `ui/lib/features/browse/for_you.dart` (ForYouData, AI row ~1084, `aiPicksSheet` ~844)
- Test: `ui/integration_test/for_you_test.dart`

**Interfaces:**
- Consumes: Task 2 `aiPicks`, `AiCandidate`, `AiChoice`; Task 3 `aiActive`, `aiProvider`, `aiModel`, `setAiProvider`, `setAiModel`; Task 4 `AiProvidersPage`, `needKey`.
- Produces: `class AiPage` (key `ai-page`), `ForYouData.ai: List<Pick>` (json key `ai`), `Future<List<Pick>> aiPicksFor(ForYouData d)`.

AI page layout (Figma 7.60 to be updated): `pageTitle('AI', 'Optional help, chosen by you. Off until you turn it on, and never shows anything past where you are.')`;
**Features** panel: Recap, Characters, Images (existing switches) + `AI Picks` (`ai.picks`, detail `Extra picks on For You`, key `ai-feature-picks`);
**Uses** panel: `Provider` row (value = active text provider name or `None`; tap → list of saved text providers with tick, plus `Add Key in AI Providers` → `AiProvidersPage`), `Model` row (value = `aiModel(active)`, tap → list from `aiModels`, tick on current), `Images` row `AI Horde` (no action in phase 1);
**Privacy** note: `AI Picks sends the titles and genres of novels you’ve read. Recap and Characters send the text of chapters you’ve read. Images send only the picture’s description to AI Horde. Keys stay on this device.`
AI Picks sheet: rows become `Provider` (value = active name or `None`) and `Model`, both open `AiPage`; caption unchanged; banner copy `Get picks chosen by AI. Free with a free key.`

`aiPicksFor`: candidates = visible picks from `top`, `genrePicks`, `different`, `like` rows, `justAdded`, deduped by url, not in library, first 40; id = index as string. If fewer than 8 → return `[]` and the row shows `_Banner(key: Key('ai-picks-few'), title: 'AI Picks needs a few more picks first', text: 'Open some novels from your sources, then refresh.')`.
Profile = `Read: ` + up to 30 library novels with reads (`title (genres)`) from `forYouSeed()`, then `Likes: …` / `Avoids: …` from `tastePicks()`.
Result `Pick` = candidate pick with `reason` replaced by the model's reason.
Flow in `ForYouViewState`: after a build saves, and when the sheet turns AI Picks on: if `aiPicksOn` → `_aiChoosing = true`; `aiActive()` null → problem banner `AiProblem.notSetUp` (title `AI isn’t set up yet`, body `Add a key in AI Providers to get picks.`, action `Add Key` → `AiProvidersPage`); else `aiPicks`; success → `d.ai` saved into `foryou.cache`, shown as `_Row(key: Key('row-ai'), title: 'Picked by AI', picks: visible(d.ai))`; failure → banner with the error string, action `Try Again`; 60 s cooldown after a failure. Remove the fake 1400 ms delay.

- [ ] **Step 1:** Extend the For You test: library novel as today; local `HttpServer` (OpenAI-compatible) at `/v1/chat/completions` answering `{"choices":[{"message":{"content":"{\"picks\":[{\"id\":\"0\",\"reason\":\"Because you read Shadow Slave\"}, …ids 1–7]}"}}]}` and `/api/tags`; set `ai.providers={"ollama":"127.0.0.1:<port>"}`, `ai.provider=ollama`, `ai.model.ollama=tiny`; turn on via `ai-picks-card` → `ai-picks-turn-on`; `until(find.byKey(Key('row-ai')))`; expect `find.textContaining('Because you read Shadow Slave')` after opening Why It's Here on the first AI card. Second case: server returns 429 → banner text `The AI is busy right now. Try again in a minute.` Third: AI on with no provider → `AI isn’t set up yet`. Assert the server received no request while `ai.picks` was off.
- [ ] **Step 2:** Drive on phone → FAIL.
- [ ] **Step 3:** Implement page, sheet, row, `aiPicksFor`.
- [ ] **Step 4:** Drive `for_you_test.dart` and `more_extras_test.dart` → PASS; `flutter analyze` clean; `cargo test --workspace --exclude bt_ffi` PASS.
- [ ] **Step 5:** Install debug APK on the phone; update `docs/later.md` (AI Picks done; recap/Who's Who/images remain) and note Figma 5.14, 7.60, 7.61 and Voice page changes. User checks real picks with their own key.

### Task 6: On This Phone — local model (user, 22 Dec) — spike first

AI Providers row `On This Phone` · `Text · free, private · one download`. Service id `local`, same `complete()` interface.
Spike before building: llama.cpp in Rust (crate `llama-cpp-2`, Android NDK arm64) running a ~1–2B GGUF (Qwen3 1.7B or
Gemma 3 1B, Q4) on the test phone; measure load time, tokens/s, RAM for one AI Picks prompt. Download reuses
`bt-core/src/local_tts.rs` (resumable, sha-pinned). Go/no-go and model choice come back to the user with numbers.
