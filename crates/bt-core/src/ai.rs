//! AI helpers' model calls (spec docs/superpowers/specs/2026-12-22-ai-system-design.md) under the reader's own key.
//!
//! Services: `gemini`, `claude`, and the OpenAI-compatible `openai`, `openrouter`, `ollama` (key = the address of the
//! computer running it). `request`/`parse` are pure so the request shapes and error mapping are tested offline.

use std::sync::LazyLock;
use std::time::Duration;

use serde_json::{json, Value};

/// Why a call failed, as the reader reads it. Never a provider code or raw JSON.
#[derive(Debug, Clone, PartialEq)]
pub enum AiError {
    BadKey,
    Busy,
    DailyLimit,
    NeedsCredits,
    ModelGone,
    NoAnswer,
}

impl std::fmt::Display for AiError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            AiError::BadKey => "That key didn’t work. Check it in AI Providers.",
            AiError::Busy => "The AI is busy right now. Try again in a minute.",
            AiError::DailyLimit => "You’ve used today’s free AI allowance. It resets tomorrow.",
            AiError::NeedsCredits => "This model needs credits on your account. Pick a free model in AI Features.",
            AiError::ModelGone => "That model isn’t available any more. Pick another in AI Features.",
            AiError::NoAnswer => "The AI didn’t answer. Check your connection and try again.",
        })
    }
}

pub struct AiCall<'a> {
    pub service: &'a str,
    pub key: &'a str,
    pub model: &'a str,
    pub system: &'a str,
    pub user: &'a str,
    /// Ask for a JSON answer.
    pub json: bool,
}

#[derive(Debug)]
pub struct Req {
    pub url: String,
    pub headers: Vec<(String, String)>,
    pub body: Value,
}

/// The services this client speaks to. Anything else is refused, so a key never goes to the wrong host.
pub const SERVICES: [&str; 6] = ["gemini", "claude", "openai", "openrouter", "ollama", "other"];

fn known(service: &str) -> Result<(), AiError> {
    if SERVICES.contains(&service) { Ok(()) } else { Err(AiError::BadKey) }
}

/// Ollama's address with a scheme and no trailing slash.
fn ollama_base(addr: &str) -> String {
    let a = addr.trim().trim_end_matches('/');
    if a.contains("://") { a.to_string() } else { format!("http://{a}") }
}

/// "Other" (Figma 7.61): any OpenAI-compatible API. Its stored value is "<base URL> <key>"; the key may be
/// missing (local servers). The key only ever goes to the base URL the reader typed.
pub fn other_parts(value: &str) -> (String, String) {
    let mut it = value.split_whitespace();
    (ollama_base(it.next().unwrap_or_default()), it.next().unwrap_or_default().to_string())
}

/// Base of an OpenAI-compatible API (ends in `/v1`).
fn compat_base(service: &str, key: &str) -> String {
    match service {
        "openrouter" => "https://openrouter.ai/api/v1".into(),
        "ollama" => format!("{}/v1", ollama_base(key)),
        "other" => other_parts(key).0,
        _ => "https://api.openai.com/v1".into(),
    }
}

fn auth_headers(service: &str, key: &str) -> Vec<(String, String)> {
    let h = |k: &str, v: &str| (k.to_string(), v.to_string());
    match service {
        "gemini" => vec![h("x-goog-api-key", key)],
        "claude" => vec![h("x-api-key", key), h("anthropic-version", "2023-06-01")],
        "ollama" => vec![],
        "other" => match other_parts(key).1.as_str() {
            "" => vec![],
            k => vec![h("authorization", &format!("Bearer {k}"))],
        },
        "openrouter" => vec![
            h("authorization", &format!("Bearer {key}")),
            h("HTTP-Referer", "https://github.com/kmhmubin/booktale"),
            h("X-Title", "Booktale"),
        ],
        _ => vec![h("authorization", &format!("Bearer {key}"))],
    }
}

pub fn request(c: &AiCall) -> Req {
    let headers = auth_headers(c.service, c.key);
    match c.service {
        "gemini" => {
            let mut body = json!({
                "systemInstruction": { "parts": [{ "text": c.system }] },
                "contents": [{ "role": "user", "parts": [{ "text": c.user }] }],
            });
            if c.json {
                body["generationConfig"] = json!({ "responseMimeType": "application/json" });
            }
            Req {
                url: format!("https://generativelanguage.googleapis.com/v1beta/models/{}:generateContent", c.model),
                headers,
                body,
            }
        }
        "claude" => Req {
            url: "https://api.anthropic.com/v1/messages".into(),
            headers,
            body: json!({
                "model": c.model,
                "max_tokens": 4096,
                "system": c.system,
                "messages": [{ "role": "user", "content": c.user }],
            }),
        },
        _ => {
            let mut body = json!({
                "model": c.model,
                "messages": [{ "role": "system", "content": c.system }, { "role": "user", "content": c.user }],
            });
            // Ollama and many OpenAI-compatible servers refuse response_format; the prompt asks for JSON anyway.
            if c.json && !matches!(c.service, "ollama" | "other") {
                body["response_format"] = json!({ "type": "json_object" });
            }
            Req { url: format!("{}/chat/completions", compat_base(c.service, c.key)), headers, body }
        }
    }
}

/// The answer text from a reply, or why there isn't one.
pub fn parse(service: &str, status: u16, body: &str) -> Result<String, AiError> {
    match status {
        200..=299 => {}
        // Gemini answers a bad key with 400 API_KEY_INVALID.
        400 if body.contains("API_KEY_INVALID") || body.contains("API key not valid") => return Err(AiError::BadKey),
        401 | 403 => return Err(AiError::BadKey),
        402 => return Err(AiError::NeedsCredits),
        404 => return Err(AiError::ModelGone),
        // Gemini "GenerateRequestsPerDay…", OpenRouter "free-models-per-day".
        429 if ["perday", "per day", "per-day", "per_day", "daily"].iter().any(|w| body.to_lowercase().contains(w)) => {
            return Err(AiError::DailyLimit);
        }
        429 | 500..=599 => return Err(AiError::Busy),
        _ => return Err(AiError::NoAnswer),
    }
    let v: Value = serde_json::from_str(body).map_err(|_| AiError::NoAnswer)?;
    let texts = |a: Option<&Value>, pick: &dyn Fn(&Value) -> Option<String>| -> String {
        a.and_then(Value::as_array).map(|a| a.iter().filter_map(pick).collect()).unwrap_or_default()
    };
    let text = match service {
        "gemini" => texts(v.pointer("/candidates/0/content/parts"), &|p| p["text"].as_str().map(String::from)),
        "claude" => texts(v.get("content"), &|p| {
            (p["type"] == "text").then(|| p["text"].as_str().map(String::from)).flatten()
        }),
        _ => v.pointer("/choices/0/message/content").and_then(Value::as_str).unwrap_or_default().to_string(),
    };
    if text.trim().is_empty() { Err(AiError::NoAnswer) } else { Ok(text) }
}

/// JSON out of a model's answer, forgiving code fences and prose around it.
pub fn json_text(text: &str) -> Option<Value> {
    let (a, b) = (text.find('{')?, text.rfind('}')?);
    serde_json::from_str(text.get(a..=b)?).ok()
}

static CLIENT: LazyLock<reqwest::blocking::Client> = LazyLock::new(|| {
    reqwest::blocking::Client::builder()
        .timeout(Duration::from_secs(90))
        .user_agent("Booktale")
        .build()
        .expect("TLS backend available")
});

fn send(method: reqwest::Method, url: &str, headers: &[(String, String)], body: Option<&Value>) -> Result<(u16, String), AiError> {
    let mut r = CLIENT.request(method, url);
    for (k, v) in headers {
        r = r.header(k, v);
    }
    if let Some(b) = body {
        r = r.header("content-type", "application/json").body(b.to_string());
    }
    let res = r.send().map_err(|_| AiError::NoAnswer)?;
    let status = res.status().as_u16();
    Ok((status, res.text().map_err(|_| AiError::NoAnswer)?))
}

/// One model call. Retries once on an empty answer; OpenRouter falls back to its free router when the chosen model
/// is gone or needs credits.
pub fn complete(c: &AiCall) -> Result<String, AiError> {
    known(c.service)?;
    let once = |c: &AiCall| {
        let r = request(c);
        let (status, body) = send(reqwest::Method::POST, &r.url, &r.headers, Some(&r.body))?;
        parse(c.service, status, &body)
    };
    match once(c) {
        Err(AiError::NoAnswer) => once(c),
        Err(AiError::ModelGone | AiError::NeedsCredits) if c.service == "openrouter" && c.model != OPENROUTER_FREE => {
            once(&AiCall { model: OPENROUTER_FREE, ..*c })
        }
        r => r,
    }
}

pub const OPENROUTER_FREE: &str = "openrouter/free";

/// Model ids the key can use; doubles as the key check.
pub fn models(service: &str, key: &str) -> Result<Vec<String>, AiError> {
    known(service)?;
    let url = match service {
        "gemini" => "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000".to_string(),
        "claude" => "https://api.anthropic.com/v1/models?limit=1000".to_string(),
        "ollama" => format!("{}/api/tags", ollama_base(key)),
        _ => format!("{}/models", compat_base(service, key)),
    };
    let (status, body) = send(reqwest::Method::GET, &url, &auth_headers(service, key), None)?;
    if !(200..300).contains(&status) {
        parse(service, status, &body)?;
        return Err(AiError::NoAnswer);
    }
    Ok(model_ids(service, &body))
}

fn model_ids(service: &str, body: &str) -> Vec<String> {
    let v: Value = serde_json::from_str(body).unwrap_or_default();
    let list = v.get("models").or_else(|| v.get("data")).and_then(Value::as_array).cloned().unwrap_or_default();
    list.iter()
        .filter(|m| {
            service != "gemini"
                || m["supportedGenerationMethods"].as_array().is_some_and(|a| a.iter().any(|x| x == "generateContent"))
        })
        .filter_map(|m| m["id"].as_str().or(m["name"].as_str()))
        .map(|s| s.trim_start_matches("models/").to_string())
        .collect()
}

// ── AI Picks (For You 5.14–5.16) ─────────────────────────────────────

#[derive(Debug, Clone, PartialEq)]
pub struct AiCandidate {
    pub id: String,
    pub title: String,
    pub genres: String,
    pub source: String,
}

#[derive(Debug, Clone, PartialEq)]
pub struct AiChoice {
    pub id: String,
    pub reason: String,
}

const PICKS_SYSTEM: &str = "You recommend web novels. Answer with JSON only.";

/// (system, user) prompts. Port of Kothagolp's OpenRouterService.rerank.
pub fn picks_prompt(profile: &str, cands: &[AiCandidate], count: usize) -> (String, String) {
    let list: String = cands.iter().map(|c| format!("{} | {} | {} | {}\n", c.id, c.title, c.genres, c.source)).collect();
    let user = format!(
        "{profile}\n\nCandidates (id | title | genres | source):\n{list}\n\
         Choose the {count} candidates this reader is most likely to love and finish. Prefer clear fits with their \
         favourites; include at most one bolder pick. For each, write one specific sentence (max 20 words) on why it \
         fits THIS reader, naming a favourite when you can. Use only ids from the list. \
         Answer as JSON: {{\"picks\":[{{\"id\":\"…\",\"reason\":\"…\"}}]}}"
    );
    (PICKS_SYSTEM.into(), user)
}

/// The model's picks, in its order: unknown ids dropped, repeats skipped, at most `count`.
pub fn parse_picks(text: &str, cands: &[AiCandidate], count: usize) -> Vec<AiChoice> {
    let Some(v) = json_text(text) else { return vec![] };
    let mut out: Vec<AiChoice> = vec![];
    for p in v["picks"].as_array().into_iter().flatten() {
        let id = match &p["id"] {
            Value::String(s) => s.trim().to_string(),
            Value::Number(n) => n.to_string(),
            _ => continue,
        };
        if out.len() < count && cands.iter().any(|c| c.id == id) && !out.iter().any(|o| o.id == id) {
            out.push(AiChoice { id, reason: p["reason"].as_str().unwrap_or_default().trim().to_string() });
        }
    }
    out
}

pub fn picks(service: &str, key: &str, model: &str, profile: &str, cands: &[AiCandidate]) -> Result<Vec<AiChoice>, AiError> {
    let (system, user) = picks_prompt(profile, cands, 8);
    let text = complete(&AiCall { service, key, model, system: &system, user: &user, json: true })?;
    let got = parse_picks(&text, cands, 8);
    if got.is_empty() { Err(AiError::NoAnswer) } else { Ok(got) }
}

// ── AI Discovery: well-known novels outside the pool, verified on the reader's sources by the app ──

#[derive(Debug, Clone, PartialEq)]
pub struct AiSuggestion {
    pub title: String,
    pub author: String,
    pub reason: String,
}

/// (system, user) prompts. Port of Kothagolp's OpenRouterService.suggestTitles.
pub fn discover_prompt(profile: &str, exclude: &[String], count: usize) -> (String, String) {
    let skip = if exclude.is_empty() { "nothing".to_string() } else { exclude.join("; ") };
    let user = format!(
        "{profile}\n\nAlready known to them (don't suggest): {skip}\n\n\
         Suggest {count} real, well-known web novels or light novels (translated Chinese/Korean/Japanese, or English \
         originals like Royal Road) that this reader would love. Use the exact English title readers search for. Only \
         suggest novels you are sure exist. For each, one sentence (max 20 words) on why it fits this reader. \
         Answer as JSON: {{\"novels\":[{{\"title\":\"…\",\"author\":\"…\",\"reason\":\"…\"}}]}}"
    );
    (PICKS_SYSTEM.into(), user)
}

/// Suggestions with a title, excluded titles dropped (case-folded), repeats skipped.
pub fn parse_discover(text: &str, exclude: &[String], count: usize) -> Vec<AiSuggestion> {
    let fold = |t: &str| t.trim().to_lowercase();
    let mut seen: Vec<String> = exclude.iter().map(|t| fold(t)).collect();
    let mut out = vec![];
    let Some(v) = json_text(text) else { return out };
    for n in v["novels"].as_array().into_iter().flatten() {
        let title = n["title"].as_str().unwrap_or_default().trim().to_string();
        if title.is_empty() || seen.contains(&fold(&title)) || out.len() >= count {
            continue;
        }
        seen.push(fold(&title));
        out.push(AiSuggestion {
            title,
            author: n["author"].as_str().unwrap_or_default().trim().to_string(),
            reason: n["reason"].as_str().unwrap_or_default().trim().to_string(),
        });
    }
    out
}

pub fn discover(service: &str, key: &str, model: &str, profile: &str, exclude: &[String]) -> Result<Vec<AiSuggestion>, AiError> {
    let (system, user) = discover_prompt(profile, exclude, 10);
    let text = complete(&AiCall { service, key, model, system: &system, user: &user, json: true })?;
    let got = parse_discover(&text, exclude, 10);
    if got.is_empty() { Err(AiError::NoAnswer) } else { Ok(got) }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn call<'a>(service: &'a str, key: &'a str, json: bool) -> AiCall<'a> {
        AiCall { service, key, model: "m", system: "S", user: "U", json }
    }

    #[test]
    fn gemini_request() {
        let r = request(&call("gemini", "K", true));
        assert!(r.url.ends_with("/v1beta/models/m:generateContent"));
        assert!(r.headers.contains(&("x-goog-api-key".into(), "K".into())));
        assert_eq!(r.body["generationConfig"]["responseMimeType"], "application/json");
        assert_eq!(r.body["systemInstruction"]["parts"][0]["text"], "S");
    }

    #[test]
    fn compat_requests() {
        let r = request(&call("openrouter", "K", true));
        assert_eq!(r.url, "https://openrouter.ai/api/v1/chat/completions");
        assert!(r.headers.contains(&("authorization".into(), "Bearer K".into())));
        assert_eq!(r.body["response_format"]["type"], "json_object");
        assert_eq!(r.body["messages"][1]["content"], "U");
        let c = request(&call("claude", "K", true));
        assert_eq!(c.body["system"], "S");
        assert!(c.headers.contains(&("anthropic-version".into(), "2023-06-01".into())));
    }

    #[test]
    fn ollama_base_forgives_address() {
        let r = request(&call("ollama", "192.168.1.5:11434/", true));
        assert_eq!(r.url, "http://192.168.1.5:11434/v1/chat/completions");
        assert!(!r.headers.iter().any(|(k, _)| k == "authorization"));
        assert!(r.body.get("response_format").is_none());
        assert_eq!(request(&call("ollama", "https://box.local", false)).url, "https://box.local/v1/chat/completions");
        let r = request(&call("other", "https://api.groq.com/openai/v1/ gsk_1", true));
        assert_eq!(r.url, "https://api.groq.com/openai/v1/chat/completions");
        assert!(r.headers.contains(&("authorization".into(), "Bearer gsk_1".into())));
        assert!(r.body.get("response_format").is_none());
        assert!(request(&call("other", "localhost:1234/v1", false)).headers.is_empty(), "no key, no header");
    }

    #[test]
    fn answers_parse() {
        assert_eq!(parse("claude", 200, r#"{"content":[{"type":"text","text":"hi"}]}"#).unwrap(), "hi");
        assert_eq!(parse("gemini", 200, r#"{"candidates":[{"content":{"parts":[{"text":"a"},{"text":"b"}]}}]}"#).unwrap(), "ab");
        assert_eq!(parse("openai", 200, r#"{"choices":[{"message":{"content":"x"}}]}"#).unwrap(), "x");
    }

    #[test]
    fn errors_map() {
        assert_eq!(parse("openai", 401, "{}"), Err(AiError::BadKey));
        assert_eq!(parse("gemini", 400, r#"{"error":{"status":"API_KEY_INVALID"}}"#), Err(AiError::BadKey));
        assert_eq!(parse("gemini", 429, r#"{"error":{"message":"GenerateRequestsPerDay"}}"#), Err(AiError::DailyLimit));
        assert_eq!(parse("openrouter", 429, "{}"), Err(AiError::Busy));
        assert_eq!(parse("openrouter", 429, r#"{"error":{"message":"Rate limit exceeded: free-models-per-day"}}"#), Err(AiError::DailyLimit));
        assert_eq!(parse("claude", 529, "{}"), Err(AiError::Busy));
        assert_eq!(parse("openrouter", 402, "{}"), Err(AiError::NeedsCredits));
        assert_eq!(parse("openai", 404, "{}"), Err(AiError::ModelGone));
        assert_eq!(parse("openai", 200, r#"{"choices":[{"message":{"content":""}}]}"#), Err(AiError::NoAnswer));
        assert_eq!(parse("openai", 200, "<html>"), Err(AiError::NoAnswer));
        assert_eq!(AiError::Busy.to_string(), "The AI is busy right now. Try again in a minute.");
    }

    #[test]
    fn unknown_service_sends_nothing() {
        assert_eq!(models("eleven", "K"), Err(AiError::BadKey));
        assert_eq!(complete(&call("eleven", "K", false)), Err(AiError::BadKey));
    }

    #[test]
    fn lenient_json() {
        assert_eq!(json_text("Sure!\n```json\n{\"a\":1}\n```").unwrap()["a"], 1);
        assert!(json_text("no json here").is_none());
    }

    #[test]
    fn model_lists() {
        let g = r#"{"models":[{"name":"models/gemini-flash-lite-latest","supportedGenerationMethods":["generateContent"]},
                              {"name":"models/embed","supportedGenerationMethods":["embedContent"]}]}"#;
        assert_eq!(model_ids("gemini", g), ["gemini-flash-lite-latest"]);
        assert_eq!(model_ids("openrouter", r#"{"data":[{"id":"openrouter/free"}]}"#), ["openrouter/free"]);
        assert_eq!(model_ids("ollama", r#"{"models":[{"name":"tiny"}]}"#), ["tiny"]);
    }

    fn cand(id: &str, title: &str) -> AiCandidate {
        AiCandidate { id: id.into(), title: title.into(), genres: "Fantasy".into(), source: "NovelBin".into() }
    }

    #[test]
    fn picks_prompt_lists_ids() {
        let (_, user) = picks_prompt("Read: X", &[cand("1", "A")], 8);
        assert!(user.contains("1 | A | Fantasy | NovelBin"));
        assert!(user.contains("Use only ids from the list"));
        assert!(user.starts_with("Read: X"));
    }

    #[test]
    fn discover_skips_known() {
        let got = parse_discover(
            r#"{"novels":[{"title":"Lord of Mysteries","author":"Cuttlefish"},{"title":" Omniscient Reader ","reason":"r"},
                {"title":"omniscient reader"},{"title":""}]}"#,
            &["lord of mysteries".into()],
            10,
        );
        assert_eq!(got.len(), 1);
        assert_eq!(got[0].title, "Omniscient Reader");
        assert!(discover_prompt("P", &["X".into()], 10).1.contains("don't suggest): X"));
    }

    #[test]
    fn picks_drop_unknown() {
        let c = vec![cand("1", "A"), cand("2", "B")];
        let got = parse_picks(
            r#"{"picks":[{"id":"2","reason":"x"},{"id":"9","reason":"y"},{"id":"2","reason":"z"},{"id":1,"reason":"w"}]}"#,
            &c,
            8,
        );
        assert_eq!(got.iter().map(|p| p.id.as_str()).collect::<Vec<_>>(), ["2", "1"]);
        assert_eq!(got[0].reason, "x");
        assert_eq!(parse_picks(r#"{"picks":[{"id":"1"},{"id":"2"}]}"#, &c, 1).len(), 1);
    }
}
