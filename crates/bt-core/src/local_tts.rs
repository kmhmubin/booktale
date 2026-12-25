//! On-device neural voices: Kokoro (82M, Apache-2.0) run by sherpa-onnx on the phone.
//!
//! The model isn't shipped in the app (about 160 MB unpacked); the Voice page downloads it once from the
//! sherpa-onnx release, streams it through bzip2 + tar into `<root>/tts_models/<name>.part`, checks the
//! archive's SHA-256 and only then renames the folder into place. Synthesis itself happens in Kotlin
//! (TtsService), which loads the files from [`kokoro_dir`].

use std::fs;
use std::io::{self, Read};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::time::Duration;

use sha2::{Digest, Sha256};

/// English Kokoro v0.19, int8: 11 voices, 24 kHz.
pub const KOKORO: &str = "kokoro-en-v0_19";
const KOKORO_URL: &str =
    "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-en-v0_19.tar.bz2";
const KOKORO_SHA256: &str = "912804855a04745fa77a30be545b3f9a5d15c4d66db00b88cbcd4921df605ac7";
/// Download size, for the button before the server says.
pub const KOKORO_BYTES: u64 = 319_625_534;

/// Kokoro's speakers in model order (voice id `kokoro:<index>`): (name, language tag, detail).
pub const KOKORO_VOICES: [(&str, &str, &str); 11] = [
    ("Heart", "en-US", "Female · warm"), // "af": the default blend
    ("Bella", "en-US", "Female"),
    ("Nicole", "en-US", "Female · soft"),
    ("Sarah", "en-US", "Female"),
    ("Sky", "en-US", "Female · bright"),
    ("Adam", "en-US", "Male"),
    ("Michael", "en-US", "Male · deep"),
    ("Emma", "en-GB", "Female"),
    ("Isabella", "en-GB", "Female"),
    ("George", "en-GB", "Male"),
    ("Lewis", "en-GB", "Male"),
];

static DONE: AtomicU64 = AtomicU64::new(0);
static TOTAL: AtomicU64 = AtomicU64::new(0);
static BUSY: AtomicBool = AtomicBool::new(false);
static CANCEL: AtomicBool = AtomicBool::new(false);

pub fn is_kokoro(voice: &str) -> bool {
    voice.starts_with("kokoro:")
}

/// The installed model folder, or None.
pub fn kokoro_dir(root: &Path) -> Option<PathBuf> {
    let d = root.join("tts_models").join(KOKORO);
    (d.join("model.onnx").is_file() || d.join("model.int8.onnx").is_file()).then_some(d)
}

/// (bytes downloaded, total bytes, running).
pub fn progress() -> (u64, u64, bool) {
    (DONE.load(Ordering::Relaxed), TOTAL.load(Ordering::Relaxed), BUSY.load(Ordering::Relaxed))
}

pub fn cancel() {
    CANCEL.store(true, Ordering::Relaxed);
}

/// Bytes the model takes on disk (0 when not installed).
pub fn kokoro_size(root: &Path) -> u64 {
    fn walk(p: &Path) -> u64 {
        fs::read_dir(p).into_iter().flatten().flatten().map(|e| match e.metadata() {
            Ok(m) if m.is_dir() => walk(&e.path()),
            Ok(m) => m.len(),
            Err(_) => 0,
        }).sum()
    }
    kokoro_dir(root).map(|d| walk(&d)).unwrap_or(0)
}

pub fn kokoro_remove(root: &Path) -> io::Result<()> {
    let _ = fs::remove_file(root.join("tts_models").join(format!("{KOKORO}.tar.bz2.part")));
    let d = root.join("tts_models").join(KOKORO);
    if d.exists() { fs::remove_dir_all(d) } else { Ok(()) }
}

/// Counts bytes as they arrive and stops when cancelled.
struct Tap<R>(R);

impl<R: Read> Read for Tap<R> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if CANCEL.load(Ordering::Relaxed) {
            return Err(io::Error::new(io::ErrorKind::Interrupted, "cancelled"));
        }
        let n = self.0.read(buf)?;
        DONE.fetch_add(n as u64, Ordering::Relaxed);
        Ok(n)
    }
}

/// Download and unpack Kokoro into `<root>/tts_models`. Blocking; poll [`progress`] meanwhile.
pub fn kokoro_install(root: &Path) -> Result<PathBuf, String> {
    if let Some(d) = kokoro_dir(root) {
        return Ok(d);
    }
    if BUSY.swap(true, Ordering::SeqCst) {
        return Err("already downloading".into());
    }
    CANCEL.store(false, Ordering::Relaxed);
    DONE.store(0, Ordering::Relaxed);
    TOTAL.store(KOKORO_BYTES, Ordering::Relaxed);
    let r = install(root, KOKORO_URL);
    BUSY.store(false, Ordering::SeqCst);
    r
}

fn cancelled() -> String {
    "cancelled".into()
}

/// Fetch `url` into `file`, resuming after dropped connections (phones change networks, Wi-Fi naps).
/// A half-finished file from an earlier try is resumed too.
fn download(url: &str, file: &Path) -> Result<(), String> {
    let client = reqwest::blocking::Client::builder()
        .user_agent("Booktale")
        .connect_timeout(Duration::from_secs(20))
        .timeout(None)
        .build()
        .map_err(|e| e.to_string())?;
    let mut last = String::new();
    for attempt in 0..8u64 {
        if CANCEL.load(Ordering::Relaxed) {
            return Err(cancelled());
        }
        if attempt > 0 {
            std::thread::sleep(Duration::from_secs(2 * attempt));
        }
        let have = fs::metadata(file).map(|m| m.len()).unwrap_or(0);
        DONE.store(have, Ordering::Relaxed);
        let mut req = client.get(url);
        if have > 0 {
            req = req.header(reqwest::header::RANGE, format!("bytes={have}-"));
        }
        let res = match req.send() {
            Ok(r) => r,
            Err(_) => {
                last = "Couldn’t reach the download. Check your connection.".into();
                continue;
            }
        };
        let status = res.status();
        if status == reqwest::StatusCode::RANGE_NOT_SATISFIABLE {
            return Ok(()); // already complete
        }
        if !status.is_success() {
            last = format!("The download answered {status}");
            continue;
        }
        let resumed = status == reqwest::StatusCode::PARTIAL_CONTENT;
        if let Some(n) = res.content_length() {
            TOTAL.store(n + if resumed { have } else { 0 }, Ordering::Relaxed);
        }
        if !resumed {
            DONE.store(0, Ordering::Relaxed);
        }
        let mut out = fs::OpenOptions::new()
            .create(true)
            .write(true)
            .append(resumed)
            .truncate(!resumed)
            .open(file)
            .map_err(|e| e.to_string())?;
        match io::copy(&mut Tap(res), &mut out) {
            Ok(_) if fs::metadata(file).map(|m| m.len()).unwrap_or(0) >= TOTAL.load(Ordering::Relaxed) => return Ok(()),
            Ok(_) => last = "The download broke off.".into(),
            Err(_) if CANCEL.load(Ordering::Relaxed) => return Err(cancelled()),
            Err(e) => last = format!("The download broke off ({e})."),
        }
    }
    Err(last)
}

fn sha256_file(file: &Path) -> io::Result<String> {
    let mut f = fs::File::open(file)?;
    let mut h = Sha256::new();
    let mut buf = vec![0u8; 1 << 16];
    loop {
        let n = f.read(&mut buf)?;
        if n == 0 {
            break;
        }
        h.update(&buf[..n]);
    }
    Ok(h.finalize().iter().map(|b| format!("{b:02x}")).collect())
}

fn install(root: &Path, url: &str) -> Result<PathBuf, String> {
    let models = root.join("tts_models");
    fs::create_dir_all(&models).map_err(|e| e.to_string())?;
    let archive = models.join(format!("{KOKORO}.tar.bz2.part"));
    download(url, &archive)?;
    if sha256_file(&archive).map_err(|e| e.to_string())? != KOKORO_SHA256 {
        let _ = fs::remove_file(&archive);
        return Err("The download didn’t match the published file. Try again.".into());
    }
    let part = models.join(format!("{KOKORO}.part"));
    let _ = fs::remove_dir_all(&part);
    let r = (|| {
        let f = fs::File::open(&archive).map_err(|e| e.to_string())?;
        tar::Archive::new(bzip2::read::BzDecoder::new(io::BufReader::new(f)))
            .unpack(&part)
            .map_err(|e| format!("Couldn’t unpack the voice ({e}). Is the device full?"))?;
        let dest = models.join(KOKORO);
        let _ = fs::remove_dir_all(&dest);
        fs::rename(part.join(KOKORO), &dest).map_err(|e| e.to_string())?;
        kokoro_dir(root).ok_or_else(|| "The download is missing the model file.".to_string())
    })();
    let _ = fs::remove_dir_all(&part);
    let _ = fs::remove_file(&archive);
    r
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn voice_ids_and_missing_model() {
        assert!(is_kokoro("kokoro:3"));
        assert!(!is_kokoro("azure:en-US-Ava"));
        let root = tempfile::tempdir().unwrap();
        assert!(kokoro_dir(root.path()).is_none());
        assert_eq!(kokoro_size(root.path()), 0);
        kokoro_remove(root.path()).unwrap();
        // A folder without the model file doesn't count as installed.
        fs::create_dir_all(root.path().join("tts_models").join(KOKORO)).unwrap();
        assert!(kokoro_dir(root.path()).is_none());
    }
}

#[cfg(test)]
mod live {
    /// Downloads the real 103 MB model: `cargo test -p bt-core kokoro_live -- --ignored`.
    #[test]
    #[ignore]
    fn kokoro_live() {
        let root = tempfile::tempdir().unwrap();
        let d = super::kokoro_install(root.path()).unwrap();
        assert!(d.join("voices.bin").is_file() && d.join("espeak-ng-data").is_dir());
        assert!(super::kokoro_size(root.path()) > 100_000_000);
        assert!(!root.path().join("tts_models").join(format!("{}.part", super::KOKORO)).exists());
    }
}
