//! App settings, stored as JSON values in the `settings` table (one row per group).

use serde::{Deserialize, Serialize};

use crate::storage::{Error, Store, now};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum Spacing {
    Tight,
    #[default]
    Normal,
    Loose,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum Margins {
    Narrow,
    #[default]
    Normal,
    Wide,
}

/// Reader appearance (Figma 3.22 Themes & Text, 3.30 Customize).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct ReaderSettings {
    /// Theme id: paper, sepia, focus, quiet, night, black.
    pub theme: String,
    /// Use the Night theme while the system is in dark mode.
    pub night_in_dark_mode: bool,
    /// Font family name, e.g. "Newsreader".
    pub font: String,
    /// Text size as a fraction of the default (1.0 = 100%).
    pub text_scale: f64,
    pub line_spacing: Spacing,
    pub margins: Margins,
    pub justify: bool,
    pub bold: bool,
}

impl Default for ReaderSettings {
    fn default() -> Self {
        Self {
            theme: "paper".into(),
            night_in_dark_mode: true,
            font: "Newsreader".into(),
            text_scale: 1.0,
            line_spacing: Spacing::Normal,
            margins: Margins::Normal,
            justify: false,
            bold: false,
        }
    }
}

pub const THEMES: [&str; 6] = ["paper", "sepia", "focus", "quiet", "night", "black"];
pub const TEXT_SCALE: (f64, f64) = (0.7, 2.0);

impl ReaderSettings {
    /// Unknown themes fall back to Paper; text size is clamped and rounded to 5% steps.
    fn sanitized(mut self) -> Self {
        if !THEMES.contains(&self.theme.as_str()) {
            self.theme = "paper".into();
        }
        if self.font.trim().is_empty() {
            self.font = "Newsreader".into();
        }
        let s = if self.text_scale.is_finite() { self.text_scale } else { 1.0 };
        self.text_scale = (s.clamp(TEXT_SCALE.0, TEXT_SCALE.1) * 20.0).round() / 20.0;
        self
    }
}

const READER: &str = "reader";

impl Store {
    /// Saved reader settings; defaults if none or unreadable.
    pub fn reader_settings(&self) -> Result<ReaderSettings, Error> {
        let json: Option<String> = self
            .conn
            .query_row("SELECT value FROM settings WHERE key = ?1", [READER], |r| r.get(0))
            .map(Some)
            .or_else(|e| if matches!(e, rusqlite::Error::QueryReturnedNoRows) { Ok(None) } else { Err(e) })?;
        Ok(json.and_then(|j| serde_json::from_str::<ReaderSettings>(&j).ok()).unwrap_or_default().sanitized())
    }

    /// Save; returns what was stored (after clamping).
    pub fn set_reader_settings(&self, s: ReaderSettings) -> Result<ReaderSettings, Error> {
        let s = s.sanitized();
        let json = serde_json::to_string(&s).map_err(|e| Error::Invalid(e.to_string()))?;
        self.conn.execute(
            "INSERT INTO settings(key, value, updated_at) VALUES(?1, ?2, ?3)
             ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at",
            rusqlite::params![READER, json, now()],
        )?;
        Ok(s)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reader_settings_default_save_and_clamp() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        assert_eq!(store.reader_settings().unwrap(), ReaderSettings::default());

        let saved = store
            .set_reader_settings(ReaderSettings {
                theme: "night".into(),
                text_scale: 3.33,
                line_spacing: Spacing::Loose,
                ..Default::default()
            })
            .unwrap();
        assert_eq!(saved.text_scale, 2.0);
        assert_eq!(store.reader_settings().unwrap(), saved);

        let odd = store
            .set_reader_settings(ReaderSettings { theme: "neon".into(), text_scale: 1.12, ..Default::default() })
            .unwrap();
        assert_eq!((odd.theme.as_str(), odd.text_scale), ("paper", 1.1));
    }
}
