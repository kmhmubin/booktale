//! HTML/XHTML -> paragraphs. Used for EPUB chapters now and online chapters in Phase 2.

use std::sync::LazyLock;

use scraper::{ElementRef, Html, Node, Selector};

use super::IMAGE;

/// Elements that start and end a paragraph.
const BLOCKS: &[&str] = &[
    "p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote", "pre", "section", "article", "header",
    "footer", "aside", "td", "th", "dt", "dd", "figcaption", "tr", "table", "ul", "ol", "dl", "figure", "hr",
    "main", "body",
];
/// Elements whose text is never shown.
const SKIP: &[&str] = &["script", "style", "head", "title", "rp", "rt", "noscript", "template"];

static BODY: LazyLock<Selector> = LazyLock::new(|| Selector::parse("body").unwrap());

struct Walk {
    out: Vec<(bool, String)>,
    buf: String,
    in_heading: usize,
}

impl Walk {
    fn flush(&mut self, heading: bool) {
        let text = clean(&self.buf.replace(IMAGE, "")).split_whitespace().collect::<Vec<_>>().join(" ");
        self.buf.clear();
        if !text.is_empty() {
            self.out.push((heading, text));
        }
    }

    fn element(&mut self, el: ElementRef) {
        let name = el.value().name();
        if SKIP.contains(&name) {
            return;
        }
        if name == "img" {
            // Lazy-loading sites keep the real address in data-src.
            let src = el.value().attr("data-src").or_else(|| el.value().attr("src")).unwrap_or("").trim();
            if !src.is_empty() && !src.starts_with("data:") {
                self.flush(self.in_heading > 0);
                self.out.push((false, format!("{IMAGE}{src}")));
            }
            return;
        }
        if name == "svg" {
            // A picture on a page of its own is often wrapped in a drawing, so it fits the screen.
            for n in el.descendants().filter_map(ElementRef::wrap).filter(|n| n.value().name() == "image") {
                let src = n.value().attrs().find(|(k, _)| k.rsplit(':').next() == Some("href")).map_or("", |(_, v)| v.trim());
                if !src.is_empty() && !src.starts_with("data:") {
                    self.flush(self.in_heading > 0);
                    self.out.push((false, format!("{IMAGE}{src}")));
                }
            }
            return;
        }
        if name == "math" {
            match el.value().attr("alttext").map(str::trim).filter(|a| !a.is_empty()) {
                Some(words) => self.buf.push_str(words),
                None => el.text().for_each(|t| self.buf.push_str(t.trim())),
            }
            return;
        }
        if name == "br" {
            // ponytail: <br> splits the paragraph (poetry, br-separated web novels); soft line breaks inside a paragraph come with spans.
            self.flush(self.in_heading > 0);
            return;
        }
        let block = BLOCKS.contains(&name);
        let heading = matches!(name, "h1" | "h2" | "h3" | "h4" | "h5" | "h6");
        if block {
            self.flush(self.in_heading > 0);
        }
        self.in_heading += heading as usize;
        for child in el.children() {
            match child.value() {
                Node::Text(t) => self.buf.push_str(t),
                Node::Element(_) => self.element(ElementRef::wrap(child).unwrap()),
                _ => {}
            }
        }
        if block {
            self.flush(self.in_heading > 0);
        }
        self.in_heading -= heading as usize;
    }
}

/// Undo site text damage every reader would otherwise show: UTF-8 that was read as Windows-1252 and saved again
/// (`â€œ` for `“`, `Ã©` for `é`, `ï»¿` for a byte-order mark), then invisible marks (BOM, zero-width space, word
/// joiner). Zero-width (non-)joiners stay: Bengali conjuncts and emoji need them.
// ponytail: whole-paragraph repair only; a paragraph that mixes damaged and good text keeps its damage
// (bar the `ï»¿` BOM, removed anyway).
fn clean(s: &str) -> String {
    let repaired = ["Ã", "Â", "â€", "ï»¿"].iter().any(|m| s.contains(m)).then(|| {
        let (bytes, _, unmappable) = encoding_rs::WINDOWS_1252.encode(s);
        if unmappable { None } else { String::from_utf8(bytes.into_owned()).ok() }
    });
    let s = repaired.flatten().unwrap_or_else(|| s.to_owned());
    s.replace("ï»¿", "").replace(['\u{FEFF}', '\u{200B}', '\u{2060}'], "")
}

/// Visible text of an HTML document as `(is_heading, text)` paragraphs, whitespace collapsed. An `<img>` is a
/// paragraph of [IMAGE] followed by its address as written (the caller resolves and stores it).
// ponytail: emphasis and links are dropped; spans come with highlights (1e).
pub fn html_paragraphs(html: &str) -> Vec<(bool, String)> {
    let doc = Html::parse_document(html);
    let root = doc.select(&BODY).next().unwrap_or_else(|| doc.root_element());
    let mut walk = Walk { out: Vec::new(), buf: String::new(), in_heading: 0 };
    walk.element(root);
    walk.flush(false);
    walk.out
}

#[cfg(test)]
mod tests {
    use super::html_paragraphs;

    #[test]
    fn blocks_headings_and_whitespace() {
        let html = r#"<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Ignored</title><style>p{}</style></head>
<body>
  <h1 class="c">Chapter <span>1</span></h1>
  <p>First   <i>para</i>graph
     wrapped.</p>
  <div><p>Nested</p> tail text</div>
  <p>&#160;</p>
  <p>Line one<br/>Line two</p>
  <script>alert(1)</script>
  <p>আমি <b>বাংলায়</b> গান গাই।</p>
</body></html>"#;
        let h = |t: &str| (true, t.to_string());
        let p = |t: &str| (false, t.to_string());
        assert_eq!(
            html_paragraphs(html),
            [
                h("Chapter 1"),
                p("First paragraph wrapped."),
                p("Nested"),
                p("tail text"),
                p("Line one"),
                p("Line two"),
                p("আমি বাংলায় গান গাই।")
            ]
        );
    }

    #[test]
    fn damaged_text_is_repaired() {
        // One site sends a double-encoded BOM before the text (24 Dec 2026).
        assert!(html_paragraphs("<div>\u{EF}\u{BB}\u{BF}\n<p>\u{FEFF}Hi\u{200B}!</p></div>") == [(false, "Hi!".to_string())]);
        assert_eq!(
            html_paragraphs("<p>â€œCafÃ© time,â€\u{9D} she said.</p><p>“Fine” — Ã is a letter</p><p>ক্‍ষ 👩‍💻</p>"),
            [
                (false, "“Café time,” she said.".to_string()),
                (false, "“Fine” — Ã is a letter".to_string()),
                (false, "ক্‍ষ 👩‍💻".to_string())
            ]
        );
    }

    #[test]
    fn no_body_and_empty() {
        assert_eq!(html_paragraphs("just text"), [(false, "just text".to_string())]);
        assert!(html_paragraphs("<html><body><p> </p></body></html>").is_empty());
        assert_eq!(
            html_paragraphs("<p>Before<img src='../i/a.jpg'/>after</p><img data-src='b.png' src='data:x'/><img src='data:y'/>"),
            [
                (false, "Before".to_string()),
                (false, "\u{FFFC}../i/a.jpg".to_string()),
                (false, "after".to_string()),
                (false, "\u{FFFC}b.png".to_string())
            ]
        );
    }
}
