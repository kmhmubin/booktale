//! AI Horde pictures (Figma 2.30, 2.36): the free, keyless image provider, run by volunteers. Anonymous use (key
//! "0000000000") is a normal Horde mode: 512×512, queued behind registered users. Flow as Xreader's
//! HordeImageClient: submit → poll `check` honouring `wait_time` → `status` for the picture (URL or base64).

use std::time::{Duration, Instant};

use base64::Engine;
use serde_json::{Value, json};

const BASE: &str = "https://stablehorde.net/api/v2";
const ANONYMOUS: &str = "0000000000";
/// Horde asks clients to name themselves: name:version:contact.
const AGENT: &str = "Booktale:1:github.com/kmhmubin/booktale";
pub const DEADLINE: Duration = Duration::from_secs(600);

#[derive(Debug, Clone, PartialEq)]
pub enum HordeError {
    Busy,
    NotAnswering,
    Censored,
}

impl std::fmt::Display for HordeError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            HordeError::Busy => "AI Horde is busy right now. Try again in a few minutes.",
            HordeError::NotAnswering => "AI Horde isn’t answering right now. Check your connection and try again.",
            HordeError::Censored => "AI Horde wouldn’t draw that. Try a different description.",
        })
    }
}

/// Styles on the Create Image sheet → words for the model.
pub fn prompt(style: &str, description: &str) -> String {
    let look = match style {
        "Watercolour" => "soft watercolour painting, paper texture",
        "Ink sketch" => "black ink sketch, cross-hatching, white background",
        "Anime" => "anime illustration, clean line art, cel shading",
        _ => "storybook illustration, warm colours, detailed",
    };
    format!("{}, {look}, high quality", description.trim())
}

pub fn submit_body(prompt: &str, seed: &str) -> Value {
    json!({
        "prompt": prompt,
        // The seed must be a string: Horde rejects a number (Xreader, proven live).
        "params": { "n": 1, "width": 512, "height": 512, "steps": 20, "sampler_name": "k_euler_a", "cfg_scale": 7.0, "seed": seed },
        "nsfw": false,
        "censor_nsfw": true,
        "models": ["stable_diffusion"],
    })
}

/// The finished picture: (img as URL or base64, censored).
pub fn parse_status(body: &str) -> Option<(String, bool)> {
    let v: Value = serde_json::from_str(body).ok()?;
    let g = v["generations"].get(0)?;
    Some((g["img"].as_str()?.to_string(), g["censored"].as_bool().unwrap_or(false)))
}

fn client() -> reqwest::blocking::Client {
    reqwest::blocking::Client::builder().timeout(Duration::from_secs(60)).user_agent(AGENT).build().expect("TLS")
}

fn once(c: &reqwest::blocking::Client, prompt: &str, seed: &str) -> Result<(Vec<u8>, bool), HordeError> {
    let started = Instant::now();
    let res = c
        .post(format!("{BASE}/generate/async"))
        .header("apikey", ANONYMOUS)
        .header("Client-Agent", AGENT)
        .header("content-type", "application/json")
        .body(submit_body(prompt, seed).to_string())
        .send()
        .map_err(|_| HordeError::NotAnswering)?;
    match res.status().as_u16() {
        200..=299 => {}
        429 | 503 => return Err(HordeError::Busy),
        _ => return Err(HordeError::NotAnswering),
    }
    let v: Value = res.text().ok().and_then(|t| serde_json::from_str(&t).ok()).ok_or(HordeError::NotAnswering)?;
    let id = v["id"].as_str().ok_or(HordeError::NotAnswering)?.to_string();
    loop {
        if started.elapsed() > DEADLINE {
            return Err(HordeError::Busy);
        }
        let Ok(r) = c.get(format!("{BASE}/generate/check/{id}")).header("Client-Agent", AGENT).send() else {
            std::thread::sleep(Duration::from_secs(5));
            continue; // a dropped poll isn't a verdict
        };
        if r.status().as_u16() == 404 {
            return Err(HordeError::NotAnswering);
        }
        let check: Value = r.text().ok().and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default();
        if check["faulted"].as_bool() == Some(true) || check["is_possible"].as_bool() == Some(false) {
            return Err(HordeError::Busy);
        }
        if check["done"].as_bool() == Some(true) {
            break;
        }
        let wait = check["wait_time"].as_f64().unwrap_or(5.0).clamp(5.0, 60.0);
        std::thread::sleep(Duration::from_secs_f64(wait));
    }
    let body = c
        .get(format!("{BASE}/generate/status/{id}"))
        .header("Client-Agent", AGENT)
        .send()
        .and_then(|r| r.text())
        .map_err(|_| HordeError::NotAnswering)?;
    let (img, censored) = parse_status(&body).ok_or(HordeError::NotAnswering)?;
    let bytes = if img.starts_with("http") {
        c.get(&img).send().and_then(|r| r.bytes()).map_err(|_| HordeError::NotAnswering)?.to_vec()
    } else {
        base64::engine::general_purpose::STANDARD.decode(img.trim()).map_err(|_| HordeError::NotAnswering)?
    };
    Ok((bytes, censored))
}

/// One picture (webp bytes). A censored frame is never shown: one retry with a new seed, then a plain sentence.
pub fn paint(prompt: &str) -> Result<Vec<u8>, HordeError> {
    let c = client();
    for attempt in 0..2 {
        let seed = (crate::storage::now() as u64 ^ (attempt * 7919)).to_string();
        let (bytes, censored) = once(&c, prompt, &seed)?;
        if !censored {
            return Ok(bytes);
        }
    }
    Err(HordeError::Censored)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn body_has_string_seed_and_safe_flags() {
        let b = submit_body("a cat", "42");
        assert_eq!(b["params"]["seed"], "42");
        assert_eq!(b["params"]["width"], 512);
        assert_eq!(b["nsfw"], false);
        assert_eq!(b["censor_nsfw"], true);
    }

    #[test]
    fn status_and_prompt() {
        assert_eq!(
            parse_status(r#"{"generations":[{"img":"https://r2/x.webp","censored":true}]}"#),
            Some(("https://r2/x.webp".into(), true))
        );
        assert_eq!(parse_status(r#"{"generations":[]}"#), None);
        assert!(prompt("Anime", " Cale, red hair ").starts_with("Cale, red hair, anime"));
    }
}
