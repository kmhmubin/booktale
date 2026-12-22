//! Online voices (spec §9.3): official speech APIs under the reader's own key, audio cached on the phone.
//!
//! A voice is `"<service>:<id>"`: `gemini:Kore` (Gemini speech models, the same Google AI Studio key as the AI
//! features, WAV) or `eleven:<voice id>` (ElevenLabs, Ogg Opus).
//! Azure Speech and Google Cloud Text-to-Speech were dropped 22 Dec 2026: their account, billing and resource setup
//! was too much for readers. Edge Read-Aloud isn't here either: since Oct 2026 Microsoft guards it with an obfuscated
//! anti-bot token meant to keep other apps out.

use sha2::{Digest, Sha256};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::LazyLock;
use std::time::{Duration, SystemTime};

/// Bounded audio cache: least recently played files go first.
pub const CACHE_MAX_BYTES: u64 = 300 * 1024 * 1024;

static CLIENT: LazyLock<reqwest::blocking::Client> = LazyLock::new(|| {
    reqwest::blocking::Client::builder()
        .timeout(Duration::from_secs(20))
        .user_agent("Booktale")
        .build()
        .expect("TLS backend available")
});

#[derive(Debug, Clone, PartialEq)]
pub struct CloudVoice {
    /// Full voice id, `"<service>:<id>"`.
    pub id: String,
    pub name: String,
    /// BCP 47 tag ("en-US"); empty when the voice speaks many languages (ElevenLabs).
    pub lang: String,
    /// Gender, style or description, as the service gives it.
    pub detail: String,
}

/// Is `voice` a cloud voice (vs. a device voice name)?
pub fn is_cloud(voice: &str) -> bool {
    matches!(voice.split_once(':'), Some(("gemini" | "eleven", _)))
}

fn hex(bytes: &[u8], n: usize) -> String {
    bytes.iter().take(n).map(|b| format!("{b:02x}")).collect()
}

/// Where `text` in `voice` lives in the cache (speed is applied by the player, so it isn't part of the key).
pub fn cache_path(root: &Path, voice: &str, text: &str) -> PathBuf {
    let v = hex(&Sha256::digest(voice.as_bytes()), 8);
    let t = hex(&Sha256::digest(text.as_bytes()), 16);
    let ext = if voice.starts_with("gemini:") { "wav" } else { "opus" };
    root.join("tts_cache").join(v).join(format!("{t}.{ext}"))
}

/// Audio file for `text` spoken by `voice`: from the cache, else from the service (then cached).
pub fn synthesize(root: &Path, voice: &str, key: &str, text: &str) -> Result<PathBuf, String> {
    let path = cache_path(root, voice, text);
    if path.is_file() {
        // Played again: move to the back of the eviction line.
        let _ = std::fs::File::options().append(true).open(&path).and_then(|f| f.set_modified(SystemTime::now()));
        return Ok(path);
    }
    let audio = fetch(voice, key, text)?;
    if audio.len() < 64 {
        return Err("the service sent no audio".into());
    }
    let dir = path.parent().ok_or("bad cache path")?;
    std::fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    let tmp = path.with_extension("part");
    std::fs::write(&tmp, &audio).and_then(|_| std::fs::rename(&tmp, &path)).map_err(|e| e.to_string())?;
    // ponytail: walks the cache every 50 writes (~10k files at the cap, a few ms); index file if it shows up.
    static WRITES: AtomicU32 = AtomicU32::new(0);
    if WRITES.fetch_add(1, Ordering::Relaxed) % 50 == 0 {
        prune(&root.join("tts_cache"), CACHE_MAX_BYTES);
    }
    Ok(path)
}

/// Delete least recently used files until the cache fits in `max` bytes.
pub fn prune(dir: &Path, max: u64) {
    let mut files: Vec<(SystemTime, u64, PathBuf)> = std::fs::read_dir(dir)
        .into_iter()
        .flatten()
        .flatten()
        .flat_map(|d| std::fs::read_dir(d.path()).into_iter().flatten().flatten())
        .filter_map(|f| {
            let m = f.metadata().ok()?;
            Some((m.modified().ok()?, m.len(), f.path()))
        })
        .collect();
    let mut total: u64 = files.iter().map(|f| f.1).sum();
    files.sort();
    for (_, len, path) in files {
        if total <= max {
            break;
        }
        if std::fs::remove_file(&path).is_ok() {
            total -= len;
        }
    }
}

/// Size of the audio cache in bytes (Storage settings).
pub fn cache_size(root: &Path) -> u64 {
    let dir = root.join("tts_cache");
    std::fs::read_dir(dir)
        .into_iter()
        .flatten()
        .flatten()
        .flat_map(|d| std::fs::read_dir(d.path()).into_iter().flatten().flatten())
        .filter_map(|f| f.metadata().ok().map(|m| m.len()))
        .sum()
}

/// Gemini's speech models (Interactions API), newest first.
const GEMINI_MODEL: &str = "gemini-3.8-flash-tts";

/// Gemini's prebuilt voices and their style, as Google describes them. Every voice speaks every language.
pub const GEMINI_VOICES: [(&str, &str); 30] = [
    ("Achernar", "Soft"),
    ("Achird", "Friendly"),
    ("Algenib", "Gravelly"),
    ("Algieba", "Smooth"),
    ("Alnilam", "Firm"),
    ("Aoede", "Breezy"),
    ("Autonoe", "Bright"),
    ("Callirrhoe", "Easy-going"),
    ("Charon", "Informative"),
    ("Despina", "Smooth"),
    ("Enceladus", "Breathy"),
    ("Erinome", "Clear"),
    ("Fenrir", "Excitable"),
    ("Gacrux", "Mature"),
    ("Iapetus", "Clear"),
    ("Kore", "Firm"),
    ("Laomedeia", "Upbeat"),
    ("Leda", "Youthful"),
    ("Orus", "Firm"),
    ("Puck", "Upbeat"),
    ("Pulcherrima", "Forward"),
    ("Rasalgethi", "Informative"),
    ("Sadachbia", "Lively"),
    ("Sadaltager", "Knowledgeable"),
    ("Schedar", "Even"),
    ("Sulafat", "Warm"),
    ("Umbriel", "Easy-going"),
    ("Vindemiatrix", "Gentle"),
    ("Zephyr", "Bright"),
    ("Zubenelgenubi", "Casual"),
];

/// One request, status checked; the service's own message on failure.
fn send(req: reqwest::blocking::RequestBuilder) -> Result<reqwest::blocking::Response, String> {
    let res = req.send().map_err(|e| if e.is_timeout() { "the voice service didn't answer".into() } else { e.to_string() })?;
    let status = res.status();
    if status.is_success() {
        return Ok(res);
    }
    let body = res.text().unwrap_or_default();
    Err(match status.as_u16() {
        // Gemini answers a bad key with 400 API_KEY_INVALID.
        400 if body.contains("API_KEY_INVALID") || body.contains("API key not valid") => {
            format!("the key was refused ({status})")
        }
        401 | 403 => format!("the key was refused ({status})"),
        // Gemini says which limit it hit, e.g. "limit: 10 requests per day on Free Tier".
        429 if body.contains("per day") => "today's free limit is used up".into(),
        429 => "the free limit is used up for now, or too many requests".into(),
        _ => format!("{status}: {}", body.chars().take(200).collect::<String>()),
    })
}

fn json(res: reqwest::blocking::Response) -> Result<serde_json::Value, String> {
    serde_json::from_slice(&res.bytes().map_err(|e| e.to_string())?).map_err(|e| e.to_string())
}

/// The first long base64 `"data"` string anywhere in a reply: the audio. Gemini nests it differently in the
/// Interactions API (`steps[].content[].data`) and in generateContent (`…inlineData.data`).
fn audio_data(v: &serde_json::Value) -> Option<&str> {
    match v {
        serde_json::Value::Object(m) => m
            .get("data")
            .and_then(|d| d.as_str())
            .filter(|d| d.len() > 100)
            .or_else(|| m.values().find_map(audio_data)),
        serde_json::Value::Array(a) => a.iter().find_map(audio_data),
        _ => None,
    }
}

fn fetch(voice: &str, key: &str, text: &str) -> Result<Vec<u8>, String> {
    let (service, name) = voice.split_once(':').ok_or("not a cloud voice")?;
    match service {
        "gemini" => {
            let body = serde_json::json!({
                "model": GEMINI_MODEL,
                "input": [{ "type": "user_input", "content": [{ "type": "text", "text": text }] }],
                "response_format": { "type": "audio" },
                "generation_config": { "speech_config": [{ "voice": name }] },
            });
            let v = send(
                CLIENT
                    .post("https://generativelanguage.googleapis.com/v1beta/interactions")
                    .header("x-goog-api-key", key)
                    .header("Content-Type", "application/json")
                    .body(body.to_string()),
            )
            .and_then(json)?;
            use base64::Engine;
            let b64 = audio_data(&v).ok_or("the service sent no audio")?;
            base64::engine::general_purpose::STANDARD.decode(b64).map_err(|e| e.to_string())
        }
        "eleven" => send(
            CLIENT
                .post(format!("https://api.elevenlabs.io/v1/text-to-speech/{name}?output_format=opus_48000_64"))
                .header("xi-api-key", key)
                .header("Content-Type", "application/json")
                .body(serde_json::json!({ "text": text, "model_id": "eleven_multilingual_v2" }).to_string()),
        )?
        .bytes()
        .map(|b| b.to_vec())
        .map_err(|e| e.to_string()),
        _ => Err("not a cloud voice".into()),
    }
}

/// Voices the service offers this key (also checks the key). `service` = gemini | eleven.
pub fn voices(service: &str, key: &str) -> Result<Vec<CloudVoice>, String> {
    let s = |v: &serde_json::Value, k: &str| v[k].as_str().unwrap_or_default().to_string();
    match service {
        "gemini" => {
            // Listing models checks the key without spending speech quota; the voices are a fixed set.
            send(CLIENT.get("https://generativelanguage.googleapis.com/v1beta/models").header("x-goog-api-key", key))?;
            Ok(GEMINI_VOICES
                .iter()
                .map(|(n, style)| CloudVoice {
                    id: format!("gemini:{n}"),
                    name: (*n).into(),
                    lang: String::new(),
                    detail: (*style).into(),
                })
                .collect())
        }
        "eleven" => {
            let list = json(send(CLIENT.get("https://api.elevenlabs.io/v1/voices").header("xi-api-key", key))?)?;
            let mut out: Vec<CloudVoice> = list["voices"]
                .as_array()
                .into_iter()
                .flatten()
                .map(|v| {
                    // Premade voices are named "Adam - Dominant, Firm": the part after the dash is a description.
                    let full = s(v, "name");
                    let (name, style) = full.split_once(" - ").unwrap_or((&full, ""));
                    let accent = v["labels"]["accent"].as_str().unwrap_or_default();
                    let accent = accent.get(..1).map(|c| c.to_uppercase() + &accent[1..]).unwrap_or_default();
                    CloudVoice {
                        id: format!("eleven:{}", s(v, "voice_id")),
                        name: name.to_string(),
                        lang: String::new(),
                        detail: [style, accent.as_str()].iter().filter(|x| !x.is_empty()).copied().collect::<Vec<_>>().join(" · "),
                    }
                })
                .collect();
            out.sort_by(|a, b| a.name.cmp(&b.name));
            Ok(out)
        }
        _ => Err("unknown service".into()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn voice_ids_and_cache_paths() {
        assert!(is_cloud("gemini:Kore") && is_cloud("eleven:abc"));
        assert!(!is_cloud("en-us-x-iol-local") && !is_cloud("azure:en-US-AvaNeural") && !is_cloud("kokoro:1"));
        let root = Path::new("/r");
        let a = cache_path(root, "gemini:Kore", "Hello.");
        assert_eq!(a, cache_path(root, "gemini:Kore", "Hello."));
        assert_eq!(a.extension().unwrap(), "wav");
        assert_eq!(cache_path(root, "eleven:x", "Hello.").extension().unwrap(), "opus");
        assert_ne!(a, cache_path(root, "gemini:Puck", "Hello."));
        assert_ne!(a, cache_path(root, "gemini:Kore", "Hello!"));
    }

    #[test]
    fn finds_gemini_audio_wherever_it_is_nested() {
        let long = "UklGR".repeat(40);
        let interactions = serde_json::json!({ "steps": [{ "content": [{ "type": "audio", "data": long }] }] });
        let generate = serde_json::json!({ "candidates": [{ "content": { "parts": [{ "inlineData": { "data": long } }] } }] });
        assert_eq!(audio_data(&interactions), Some(long.as_str()));
        assert_eq!(audio_data(&generate), Some(long.as_str()));
        assert_eq!(audio_data(&serde_json::json!({ "id": "x", "data": "short" })), None);
    }

    #[test]
    fn cache_hit_skips_the_network_and_prune_keeps_newest() {
        let tmp = tempfile::tempdir().unwrap();
        let p = cache_path(tmp.path(), "eleven:v", "Hi.");
        std::fs::create_dir_all(p.parent().unwrap()).unwrap();
        std::fs::write(&p, [0u8; 100]).unwrap();
        // Bad key, but cached: no request made.
        assert_eq!(synthesize(tmp.path(), "eleven:v", "", "Hi.").unwrap(), p);
        let old = cache_path(tmp.path(), "eleven:v", "Old.");
        std::fs::write(&old, [0u8; 100]).unwrap();
        std::fs::File::options().append(true).open(&old).unwrap().set_modified(SystemTime::UNIX_EPOCH).unwrap();
        prune(&tmp.path().join("tts_cache"), 150);
        assert!(p.exists() && !old.exists());
        assert_eq!(cache_size(tmp.path()), 100);
    }
}
