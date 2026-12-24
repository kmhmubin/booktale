//! Backup & Sync › Backup and Restore (Figma 7.30, 7.31, 7.36–7.38).

use super::library::with;

pub struct BackupItem {
    pub path: String,
    /// Unix seconds.
    pub at: i64,
    pub novels: u32,
    pub bytes: u64,
}

pub struct BackupState {
    pub auto: bool,
    /// Unix seconds of the last backup, 0 = never.
    pub last: i64,
}

pub fn backup_state() -> Result<BackupState, String> {
    with(|s| s.backup_prefs()).map(|p| BackupState { auto: p.auto, last: p.last })
}

pub fn set_backup_auto(enabled: bool) -> Result<(), String> {
    with(|s| s.set_backup_auto(enabled))
}

/// Backups on this device, newest first.
pub fn backup_list() -> Result<Vec<BackupItem>, String> {
    with(|s| s.backups()).map(|all| {
        all.into_iter()
            .map(|b| BackupItem { path: b.path.display().to_string(), at: b.at, novels: b.novels, bytes: b.bytes })
            .collect()
    })
}

/// Back Up Now. Returns how many novels it holds.
pub fn backup_now() -> Result<u32, String> {
    with(|s| s.backup_now()).map(|b| b.novels)
}

/// Replace the library with the backup at `path`. Returns its novel count.
pub fn restore_backup(path: String) -> Result<u32, String> {
    let n = with(|s| s.restore_backup(std::path::Path::new(&path)))?;
    super::library::forget_prefs();
    // The restored library brings its own site checks; drop cached source lists from the old one.
    for (host, (cookie, ua)) in with(|s| s.clearances())? {
        bt_core::net::set_clearance(&host, &cookie, &ua);
    }
    super::sources::forget_all_lists();
    Ok(n)
}

/// An LNReader backup's library: its `Category.json` ("" when absent) and each `NovelAndChapters/*.json`.
pub struct LnreaderBackup {
    pub categories: String,
    pub novels: Vec<String>,
}

/// Read the LNReader backup zip at `path`. Older LNReader nests the same entries in a `data.zip` inside it.
pub fn read_lnreader_backup(path: String) -> Result<LnreaderBackup, String> {
    let file = std::fs::File::open(&path).map_err(|e| e.to_string())?;
    let zip = zip::ZipArchive::new(file).map_err(|_| "Not an LNReader backup".to_owned())?;
    lnreader_entries(zip, true)
}

fn lnreader_entries<R: std::io::Read + std::io::Seek>(
    mut zip: zip::ZipArchive<R>,
    nested: bool,
) -> Result<LnreaderBackup, String> {
    use std::io::Read;
    let mut out = LnreaderBackup { categories: String::new(), novels: Vec::new() };
    let mut data = None;
    for i in 0..zip.len() {
        let mut e = zip.by_index(i).map_err(|e| e.to_string())?;
        let name = e.name().map_err(|e| e.to_string())?.into_owned();
        let wanted = name == "Category.json"
            || (name.starts_with("NovelAndChapters/") && name.ends_with(".json"))
            || (nested && name == "data.zip");
        if !wanted || e.is_dir() {
            continue;
        }
        let mut bytes = Vec::new();
        e.read_to_end(&mut bytes).map_err(|e| e.to_string())?;
        match name.as_str() {
            "data.zip" => data = Some(bytes),
            "Category.json" => out.categories = String::from_utf8_lossy(&bytes).into_owned(),
            _ => out.novels.push(String::from_utf8_lossy(&bytes).into_owned()),
        }
    }
    if out.novels.is_empty() {
        if let Some(bytes) = data {
            let inner = zip::ZipArchive::new(std::io::Cursor::new(bytes)).map_err(|e| e.to_string())?;
            return lnreader_entries(inner, false);
        }
        return Err("Not an LNReader backup".to_owned());
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use std::io::Write;

    fn zip_of(entries: &[(&str, &[u8])]) -> Vec<u8> {
        let mut w = zip::ZipWriter::new(std::io::Cursor::new(Vec::new()));
        for (name, bytes) in entries {
            w.start_file(*name, zip::write::SimpleFileOptions::default()).unwrap();
            w.write_all(bytes).unwrap();
        }
        w.finish().unwrap().into_inner()
    }

    #[test]
    fn reads_lnreader_backups_new_and_nested() {
        let dir = std::env::temp_dir().join(format!("bt-lnr-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let entries: &[(&str, &[u8])] = &[
            ("Version.json", br#"{"formatVersion":2}"#),
            ("Category.json", b"[]"),
            ("NovelAndChapters/1.json", br#"{"id":1}"#),
            ("Covers/1", b"png"),
        ];
        let flat = dir.join("flat.zip");
        std::fs::write(&flat, zip_of(entries)).unwrap();
        let b = super::read_lnreader_backup(flat.display().to_string()).unwrap();
        assert_eq!((b.categories.as_str(), b.novels), ("[]", vec![r#"{"id":1}"#.to_owned()]));

        let old = dir.join("old.zip");
        std::fs::write(&old, zip_of(&[("data.zip", &zip_of(entries)), ("download.zip", b"")])).unwrap();
        assert_eq!(super::read_lnreader_backup(old.display().to_string()).unwrap().novels.len(), 1);

        let json = dir.join("kothagolp.json");
        std::fs::write(&json, b"{}").unwrap();
        assert!(super::read_lnreader_backup(json.display().to_string()).is_err());
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
