//! Collects the plugins at `plugins/` (optional, not in git) for debug builds: every `<id>.js` with its
//! `icons/<id>.png`, and `index.json`. Without that folder the app is built with no sources.
use std::fmt::Write;
use std::path::{Path, PathBuf};

fn files(dir: &Path, ext: &str) -> Vec<PathBuf> {
    let mut v: Vec<PathBuf> = std::fs::read_dir(dir)
        .into_iter()
        .flatten()
        .filter_map(|e| Some(e.ok()?.path()))
        .filter(|p| p.extension().is_some_and(|e| e == ext))
        .collect();
    v.sort();
    v
}

fn main() {
    let dir = Path::new(&std::env::var("CARGO_MANIFEST_DIR").unwrap()).join("../../plugins");
    println!("cargo::rerun-if-changed={}", dir.display());
    let index = dir.join("index.json");
    let (mut code, mut icons) = (String::new(), String::new());
    let text = if index.is_file() {
        for p in files(&dir, "js") {
            write!(code, "({:?}, include_str!({p:?})), ", p.file_name().unwrap()).unwrap();
        }
        for p in files(&dir.join("icons"), "png") {
            write!(icons, "({:?}, include_bytes!({p:?})), ", p.file_stem().unwrap()).unwrap();
        }
        format!("include_str!({index:?})")
    } else {
        "\"\"".into()
    };
    let out = format!(
        "const SNAPSHOT_INDEX: &str = {text};\nconst SNAPSHOT: &[(&str, &str)] = &[{code}];\nconst SNAPSHOT_ICONS: &[(&str, &[u8])] = &[{icons}];\n"
    );
    std::fs::write(Path::new(&std::env::var("OUT_DIR").unwrap()).join("snapshot.rs"), out).unwrap();
}
