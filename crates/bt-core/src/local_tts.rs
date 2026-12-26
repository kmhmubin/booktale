//! On-device neural voices, run by sherpa-onnx on the phone: Supertonic 3 (fast, 31 languages) and Kokoro v1.0
//! (English).
//!
//! No model ships in the app; the voice's page downloads it once from the sherpa-onnx release, checks the
//! archive's SHA-256, unpacks the files the app uses into `<root>/tts_models/<name>.part` and only then renames the
//! folder into place. Synthesis itself happens in Kotlin (LocalVoice.kt), which asks [`plan`] what to run.

use std::fs;
use std::io::{self, Read};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::Mutex;
use std::time::Duration;

use sha2::{Digest, Sha256};

use crate::g2p::G2p;

/// One downloadable model.
pub struct Model {
    /// Voice ids are `<id>:<index into voices>`, saved in settings: never reorder `voices`.
    pub id: &'static str,
    folder: &'static str,
    sha256: &'static str,
    /// Download size, for the button before the server says.
    pub bytes: u64,
    /// What to keep from the archive; empty = everything. Kokoro's also carries espeak-ng data (GPL) and Chinese
    /// dictionaries, none of it used here.
    keep: &'static [&'static str],
    /// Small files fetched besides the archive: (name, URL, SHA-256).
    extras: &'static [(&'static str, &'static str, &'static str)],
    /// The file that proves it's installed.
    main: &'static str,
    pub voices: &'static [Voice],
}

pub struct Voice {
    /// The speaker's number inside the model.
    sid: u32,
    pub name: &'static str,
    /// Accent for the list; "" = speaks every language the model does.
    pub lang: &'static str,
    pub detail: &'static str,
}

const fn v(sid: u32, name: &'static str, lang: &'static str, detail: &'static str) -> Voice {
    Voice { sid, name, lang, detail }
}

pub const MODELS: [Model; 2] = [
    Model {
        id: "supertonic",
        folder: "sherpa-onnx-supertonic-3-tts-int8-2026-05-11",
        sha256: "82fa96f91c4ef8abaae3a14a3f4153facf88bed821d1f7331cec2700f432c427",
        bytes: 128_774_318,
        keep: &[],
        extras: &[],
        main: "vector_estimator.int8.onnx",
        // Supertone only numbers its voices (F1–F5, M1–M5); the descriptions are theirs, shortened.
        voices: &[
            v(0, "Female 1", "", "Calm, slightly low"),
            v(1, "Female 2", "", "Bright and playful"),
            v(2, "Female 3", "", "Clear announcer"),
            v(3, "Female 4", "", "Crisp and confident"),
            v(4, "Female 5", "", "Gentle and soothing"),
            v(5, "Male 1", "", "Lively and upbeat"),
            v(6, "Male 2", "", "Deep and serious"),
            v(7, "Male 3", "", "Polished, authoritative"),
            v(8, "Male 4", "", "Soft and youthful"),
            v(9, "Male 5", "", "Warm storyteller"),
        ],
    },
    Model {
        id: "kokoro",
        folder: "kokoro-multi-lang-v1_0",
        sha256: "554078e536e7f426be00f3bda601307dbc26b3baa3607af962abe61fe167c25c",
        bytes: 349_894_751,
        keep: &["model.onnx", "voices.bin", "tokens.txt", "lexicon-us-en.txt", "lexicon-gb-en.txt", "LICENSE"],
        extras: &[
            (
                "g2p-us.safetensors",
                "https://huggingface.co/PeterReid/graphemes_to_phonemes_en_us/resolve/a5631b285d18d59483c32c0c3379cb9fac924f4b/model.safetensors",
                "dc4a02e62d4fcb4bb4097ecf00db89b8e1a12a549a52ab6adfbba220b80a55c5",
            ),
            (
                "g2p-us.json",
                "https://huggingface.co/PeterReid/graphemes_to_phonemes_en_us/resolve/a5631b285d18d59483c32c0c3379cb9fac924f4b/config.json",
                "8deb3537fb29c63cd9f20d75515ae06e4c92f1b6db0703a2d45bca95b33a53a4",
            ),
            (
                "g2p-gb.safetensors",
                "https://huggingface.co/PeterReid/graphemes_to_phonemes_en_gb/resolve/d8357d5067fa26a5c34134d6bbcf4bbf000c0ac8/model.safetensors",
                "4994f474bb6f4584076a4e98189caaec11aa3f773a0d82d5bc263a03dd07e703",
            ),
            (
                "g2p-gb.json",
                "https://huggingface.co/PeterReid/graphemes_to_phonemes_en_gb/resolve/d8357d5067fa26a5c34134d6bbcf4bbf000c0ac8/config.json",
                "e4f248e6af0cfb6cb54aea6ff0168d16b6f3cdabed438c487cde4ab0815d1bac",
            ),
        ],
        main: "model.onnx",
        // Order from Kokoro v0.19, so a voice picked before v1.0 stays the same person.
        voices: &[
            v(3, "Heart", "en-US", "Female · warm"),
            v(2, "Bella", "en-US", "Female"),
            v(6, "Nicole", "en-US", "Female · soft"),
            v(9, "Sarah", "en-US", "Female"),
            v(10, "Sky", "en-US", "Female · bright"),
            v(11, "Adam", "en-US", "Male"),
            v(16, "Michael", "en-US", "Male · deep"),
            v(21, "Emma", "en-GB", "Female"),
            v(22, "Isabella", "en-GB", "Female"),
            v(26, "George", "en-GB", "Male"),
            v(27, "Lewis", "en-GB", "Male"),
        ],
    },
];

/// Languages Supertonic 3 speaks.
const SUPERTONIC_LANGS: [&str; 31] = [
    "en", "ko", "ja", "ar", "bg", "cs", "da", "de", "el", "es", "et", "fi", "fr", "hi", "hr", "hu", "id", "it", "lt",
    "lv", "nl", "pl", "pt", "ro", "ru", "sk", "sl", "sv", "tr", "uk", "vi",
];

/// Kokoro v0.19 needed espeak-ng (GPL); its folder is cleared when v1.0 is installed or removed.
const OLD_KOKORO: &str = "kokoro-en-v0_19";

static DONE: AtomicU64 = AtomicU64::new(0);
static TOTAL: AtomicU64 = AtomicU64::new(0);
static BUSY: AtomicBool = AtomicBool::new(false);
static CANCEL: AtomicBool = AtomicBool::new(false);
/// Which model is downloading.
static CURRENT: Mutex<&str> = Mutex::new("");

pub fn model(id: &str) -> Result<&'static Model, String> {
    MODELS.iter().find(|m| m.id == id).ok_or_else(|| format!("no voice model {id}"))
}

impl Model {
    /// The installed folder, or None.
    pub fn dir(&self, root: &Path) -> Option<PathBuf> {
        let d = root.join("tts_models").join(self.folder);
        d.join(self.main).is_file().then_some(d)
    }

    /// (bytes downloaded, total bytes, running).
    pub fn progress(&self) -> (u64, u64, bool) {
        let mine = BUSY.load(Ordering::Relaxed) && *CURRENT.lock().unwrap() == self.id;
        (DONE.load(Ordering::Relaxed), TOTAL.load(Ordering::Relaxed), mine)
    }
}

/// What LocalVoice.kt needs to say `text` in `voice` ("kokoro:3"): "folder\nspeaker\nextra". Extra is Kokoro's
/// phonemes or Supertonic's language.
pub fn plan(root: &Path, voice: &str, text: &str, lang: &str) -> Result<String, String> {
    let (id, n) = voice.split_once(':').ok_or("not a downloaded voice")?;
    let m = model(id)?;
    let dir = m.dir(root).ok_or("this voice isn’t downloaded")?;
    let voice = n.parse::<usize>().ok().and_then(|i| m.voices.get(i)).ok_or("no such voice")?;
    let code = lang.split(['-', '_']).next().unwrap_or("").to_lowercase();
    let code = if code.is_empty() { "en" } else { &code };
    let extra = if id == "kokoro" {
        if code != "en" {
            return Err(format!("Kokoro doesn’t speak {code}"));
        }
        // ponytail: the dictionary in use (~8 MB) stays loaded until the app closes.
        static G2P: Mutex<Option<(String, G2p)>> = Mutex::new(None);
        let mut g = G2P.lock().unwrap_or_else(|e| e.into_inner());
        if g.as_ref().is_none_or(|(l, _)| l != voice.lang) {
            *g = Some((voice.lang.into(), G2p::load(&dir, voice.lang == "en-GB")?));
        }
        let p = g.as_ref().map(|(_, g)| g.phonemes(text)).unwrap_or_default();
        if p.is_empty() {
            return Err("nothing Kokoro can say".into());
        }
        p
    } else if SUPERTONIC_LANGS.contains(&code) {
        code.to_string()
    } else {
        return Err(format!("Supertonic doesn’t speak {code}"));
    };
    Ok(format!("{}\n{}\n{extra}", dir.display(), voice.sid))
}

pub fn cancel() {
    CANCEL.store(true, Ordering::Relaxed);
}

impl Model {
    /// Bytes the model takes on disk (0 when not installed).
    pub fn size(&self, root: &Path) -> u64 {
        let files = self.dir(root).and_then(|d| fs::read_dir(d).ok()); // flat folder: see `install`
        files.into_iter().flatten().flatten().filter_map(|e| e.metadata().ok()).map(|m| m.len()).sum()
    }

    pub fn remove(&self, root: &Path) -> io::Result<()> {
        let models = root.join("tts_models");
        let _ = fs::remove_file(models.join(format!("{}.tar.bz2.part", self.folder)));
        self.remove_old(&models);
        let d = models.join(self.folder);
        if d.exists() { fs::remove_dir_all(d) } else { Ok(()) }
    }

    fn remove_old(&self, models: &Path) {
        if self.id == "kokoro" {
            let _ = fs::remove_dir_all(models.join(OLD_KOKORO));
            let _ = fs::remove_file(models.join(format!("{OLD_KOKORO}.tar.bz2.part")));
        }
    }

    /// Download and unpack into `<root>/tts_models`. Blocking; poll [`Model::progress`] meanwhile.
    pub fn install(&self, root: &Path) -> Result<PathBuf, String> {
        if let Some(d) = self.dir(root) {
            return Ok(d);
        }
        if BUSY.swap(true, Ordering::SeqCst) {
            return Err("Another voice is downloading. Try again when it’s done.".into());
        }
        *CURRENT.lock().unwrap() = self.id;
        CANCEL.store(false, Ordering::Relaxed);
        DONE.store(0, Ordering::Relaxed);
        TOTAL.store(self.bytes, Ordering::Relaxed);
        let r = install(self, root);
        BUSY.store(false, Ordering::SeqCst);
        r
    }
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
        let mut total = 0;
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
            total = n + if resumed { have } else { 0 };
            TOTAL.store(total, Ordering::Relaxed);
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
            Ok(_) if fs::metadata(file).map(|m| m.len()).unwrap_or(0) >= total => return Ok(()),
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

fn install(m: &Model, root: &Path) -> Result<PathBuf, String> {
    let models = root.join("tts_models");
    fs::create_dir_all(&models).map_err(|e| e.to_string())?;
    m.remove_old(&models); // makes room first
    let archive = models.join(format!("{}.tar.bz2.part", m.folder));
    fetch(
        &format!("https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/{}.tar.bz2", m.folder),
        &archive,
        m.sha256,
    )?;
    let part = models.join(format!("{}.part", m.folder));
    let _ = fs::remove_dir_all(&part);
    let r = (|| {
        fs::create_dir_all(&part).map_err(|e| e.to_string())?;
        unpack(&archive, &part, m.keep).map_err(|e| format!("Couldn’t unpack the voice ({e}). Is the device full?"))?;
        for (name, url, sha) in m.extras {
            fetch(url, &part.join(name), sha)?;
        }
        let dest = models.join(m.folder);
        let _ = fs::remove_dir_all(&dest);
        fs::rename(&part, &dest).map_err(|e| e.to_string())?;
        m.dir(root).ok_or_else(|| "The download is missing the model file.".to_string())
    })();
    let _ = fs::remove_dir_all(&part);
    // Kept after a failed small file, so trying again doesn't download it all once more.
    if r.is_ok() {
        let _ = fs::remove_file(&archive);
    }
    if CANCEL.load(Ordering::Relaxed) && r.is_err() { Err(cancelled()) } else { r }
}

fn fetch(url: &str, file: &Path, sha256: &str) -> Result<(), String> {
    download(url, file)?;
    if sha256_file(file).map_err(|e| e.to_string())? != sha256 {
        let _ = fs::remove_file(file);
        return Err("The download didn’t match the published file. Try again.".into());
    }
    Ok(())
}

/// The archive's top-level files (its one folder stripped), or just those in `keep`. Subfolders are never used.
fn unpack(archive: &Path, to: &Path, keep: &[&str]) -> io::Result<()> {
    let f = io::BufReader::new(fs::File::open(archive)?);
    for e in tar::Archive::new(bzip2::read::BzDecoder::new(f)).entries()? {
        let mut e = e?;
        if CANCEL.load(Ordering::Relaxed) {
            return Err(io::Error::other("cancelled"));
        }
        let path = e.path()?.into_owned();
        let path = path.strip_prefix(".").unwrap_or(&path);
        let mut parts = path.components().skip(1);
        let (Some(std::path::Component::Normal(name)), None) = (parts.next(), parts.next()) else { continue };
        if e.header().entry_type().is_file() && (keep.is_empty() || keep.iter().any(|k| name == *k)) {
            io::copy(&mut e, &mut fs::File::create(to.join(name))?)?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn missing_model() {
        let root = tempfile::tempdir().unwrap();
        for m in &MODELS {
            assert!(m.dir(root.path()).is_none());
            assert_eq!(m.size(root.path()), 0);
            m.remove(root.path()).unwrap();
            // A folder without the model file doesn't count as installed.
            fs::create_dir_all(root.path().join("tts_models").join(m.folder)).unwrap();
            assert!(m.dir(root.path()).is_none());
            assert!(plan(root.path(), &format!("{}:0", m.id), "Hi", "").is_err());
        }
    }

    #[test]
    fn supertonic_plan() {
        let root = tempfile::tempdir().unwrap();
        let m = model("supertonic").unwrap();
        let d = root.path().join("tts_models").join(m.folder);
        fs::create_dir_all(&d).unwrap();
        fs::write(d.join(m.main), "x").unwrap();
        let ask = |voice, lang| plan(root.path(), voice, "Hi", lang);
        assert_eq!(ask("supertonic:9", "fr-CA").unwrap(), format!("{}\n9\nfr", d.display()));
        assert!(ask("supertonic:9", "").unwrap().ends_with("\nen"));
        assert!(ask("supertonic:9", "zh").is_err());
        assert!(ask("supertonic:10", "en").is_err());
        assert!(ask("gemini:Kore", "en").is_err());
    }

    #[test]
    fn unpack_keeps_only_whats_used() {
        let t = tempfile::tempdir().unwrap();
        let file = t.path().join("a.tar.bz2");
        let mut b = tar::Builder::new(bzip2::write::BzEncoder::new(fs::File::create(&file).unwrap(), Default::default()));
        for name in ["m/model.onnx", "m/lexicon-zh.txt", "m/espeak-ng-data/en_dict"] {
            let mut h = tar::Header::new_gnu();
            h.set_size(1);
            h.set_mode(0o644);
            b.append_data(&mut h, name, &b"x"[..]).unwrap();
        }
        b.into_inner().unwrap().finish().unwrap();
        let list = |keep: &[&str]| {
            let to = tempfile::tempdir().unwrap();
            unpack(&file, to.path(), keep).unwrap();
            let mut n: Vec<_> = fs::read_dir(to.path()).unwrap().map(|e| e.unwrap().file_name().into_string().unwrap()).collect();
            n.sort();
            n
        };
        assert_eq!(list(&["model.onnx"]), ["model.onnx"]);
        assert_eq!(list(&[]), ["lexicon-zh.txt", "model.onnx"]);
    }
}

#[cfg(test)]
mod live {
    /// Downloads the real models (480 MB): `cargo test -p bt-core local_tts_live -- --ignored`.
    #[test]
    #[ignore]
    fn local_tts_live() {
        let root = tempfile::tempdir().unwrap();
        for m in &super::MODELS {
            let d = m.install(root.path()).unwrap();
            assert!(!d.join("espeak-ng-data").exists());
            assert!(m.size(root.path()) > 100_000_000);
            println!("{}", super::plan(root.path(), &format!("{}:1", m.id), "Xiao Yan bowed.", "en").unwrap());
        }
    }
}
