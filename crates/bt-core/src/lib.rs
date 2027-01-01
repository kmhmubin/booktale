//! Booktale core. Modules are added phase by phase (spec §6).

pub mod ai;
pub mod backup;
pub mod badges;
pub mod bloat;
pub mod bookmarks;
pub mod catalog;
pub mod cloud_books;
pub mod cloud_tts;
pub mod local_tts;
pub mod downloads;
pub mod drive;
pub mod dropbox;
pub mod export;
pub mod extensions;
pub mod folder;
pub mod formats;
pub mod found;
pub mod g2p;
pub mod horde;
pub mod import;
pub mod library;
pub mod local_meta;
pub mod lore;
pub mod marks;
pub mod metadata;
pub mod model;
pub mod net;
pub mod pdf;
pub mod picture;
pub mod recommend;
pub mod remote;
pub mod replace;
pub mod search;
pub mod settings;
pub mod migrate;
pub mod stats;
pub mod storage;
pub mod sync;
pub mod text;
pub mod trackers;
pub mod tts;
pub mod updates;
pub mod widgets;

/// Hello-world probe used by the app and CLI to prove the Rust core is wired in.
pub fn hello(name: &str) -> String {
    format!("Hello, {name}! Booktale core v{}", env!("CARGO_PKG_VERSION"))
}

#[cfg(test)]
mod tests {
    #[test]
    fn hello_names_caller_and_version() {
        let s = super::hello("Tom");
        assert!(s.starts_with("Hello, Tom!"));
        assert!(s.contains(env!("CARGO_PKG_VERSION")));
    }
}
