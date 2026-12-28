//! DjVu files, decoded in Rust (djvu-rs) and shown by the same page viewer as PDFs: ui/lib/features/reader/djvu.dart
//! gives the viewer these pages, so importing, bookmarks, search and Read as Text are the PDF ones.

use std::collections::HashMap;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use djvu_rs::annotation::Shape;
use djvu_rs::djvu_document::{DjVuBookmark, DjVuPage, MmapDocument};
use djvu_rs::djvu_render::{Quality, RenderOptions, RenderRect, RenderRequest};
use djvu_rs::resource_limits::ResourceLimits;
use djvu_rs::text::{TextZone, TextZoneKind};
use djvu_rs::{Rotation, render_cache};

use super::pdf::PdfEntry;

/// Decoded layers kept over all open files; the phones this runs on have 4 GB.
const CACHE: usize = 96 << 20;
/// A page claiming more than this isn't drawn: it wouldn't fit in memory.
const MAX_DECODED: u64 = 600 << 20;

struct Open {
    file: MmapDocument,
    /// What a link can call a page: its file name or its title.
    names: HashMap<String, u32>,
}

static OPEN: Mutex<Option<HashMap<u32, Arc<Open>>>> = Mutex::new(None);

fn all() -> MutexGuard<'static, Option<HashMap<u32, Arc<Open>>>> {
    OPEN.lock().unwrap_or_else(PoisonError::into_inner)
}

fn doc(id: u32) -> Result<Arc<Open>, String> {
    all().as_ref().and_then(|m| m.get(&id).cloned()).ok_or_else(|| "closed".to_owned())
}

pub struct DjvuFile {
    pub id: u32,
    /// Width and height of each page as shown, in points (1/72 inch).
    pub sizes: Vec<f32>,
    pub entries: Vec<PdfEntry>,
}

fn sideways(p: &DjVuPage) -> bool {
    matches!(p.rotation(), Rotation::Cw90 | Rotation::Ccw90)
}

/// As shown, in the file's own pixels.
fn shown(p: &DjVuPage) -> (u32, u32) {
    let (w, h) = (p.width() as u32, p.height() as u32);
    if sideways(p) { (h, w) } else { (w, h) }
}

/// Points per pixel. Some files say 0 or nonsense.
fn scale(p: &DjVuPage) -> f32 {
    let dpi = p.dpi();
    72.0 / if (25..=6000).contains(&dpi) { dpi as f32 } else { 300.0 }
}

impl Open {
    /// `#12`, `#p0012.djvu`, `#+1` and `#-1` (from page `from`).
    fn target(&self, url: &str, from: u32) -> Option<u32> {
        let name = url.strip_prefix('#')?;
        let count = self.file.page_count() as u32;
        let step = |s: &str| s.parse::<i64>().ok().map(|n| n + from as i64);
        let page = match self.names.get(name) {
            Some(&p) => p as i64,
            None if name.starts_with(['+', '-']) => step(name)?,
            None => name.parse::<i64>().ok()? - 1,
        };
        (0..count as i64).contains(&page).then_some(page as u32)
    }

    fn entries(&self, marks: &[DjVuBookmark], depth: u32, out: &mut Vec<PdfEntry>) {
        for m in marks {
            if let Some(page) = self.target(&m.url, 0) {
                out.push(PdfEntry { title: m.title.clone(), page, top: None, depth });
            }
            // Like PDFs: nothing deeper is ever a chapter.
            if depth < 3 {
                self.entries(&m.children, depth + 1, out);
            }
        }
    }
}

pub fn djvu_open(path: String) -> Result<DjvuFile, String> {
    // SAFETY: the file is the library's own copy, or the picker's copy in our cache. Booktale never writes to one in
    // place, only moves or deletes it, which leaves the mapping intact; no other app can reach the folder.
    let file = unsafe { MmapDocument::open(&path) }.map_err(|e| e.to_string())?;
    render_cache::set_budget(CACHE);
    let mut names = HashMap::new();
    let pages = file.document().component_directory().unwrap_or_default().into_iter().filter(|c| c.kind == 'P');
    for (i, c) in pages.enumerate() {
        names.entry(c.id).or_insert(i as u32);
        names.entry(c.title).or_insert(i as u32);
    }
    let mut sizes = Vec::with_capacity(file.page_count() * 2);
    for i in 0..file.page_count() {
        let p = file.page(i).map_err(|e| e.to_string())?;
        let ((w, h), s) = (shown(p), scale(p));
        sizes.extend([(w as f32 * s).max(1.0), (h as f32 * s).max(1.0)]);
    }
    let open = Open { file, names };
    let mut entries = Vec::new();
    open.entries(open.file.document().bookmarks(), 0, &mut entries);
    static NEXT: AtomicU32 = AtomicU32::new(1);
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    all().get_or_insert_default().insert(id, Arc::new(open));
    Ok(DjvuFile { id, sizes, entries })
}

#[flutter_rust_bridge::frb(sync)]
pub fn djvu_close(id: u32) {
    if let Some(m) = all().as_mut() {
        m.remove(&id);
    }
}

/// How much of a page's picture to read. Shown small, djvu-rs reads only its first layer, which is enough when that
/// holds most of it, as in files made by DjVuLibre (74 slices or so); in files with thin layers it is flat grey.
fn quality(p: &DjVuPage, small: bool) -> Quality {
    const ENOUGH: usize = 74;
    let layers = p.bg44_chunks();
    if !small || layers.len() < 2 {
        return Quality::Full;
    }
    // Each layer starts with its number and how many slices it holds.
    let mut sum = 0;
    let enough = layers.iter().position(|l| {
        sum += l.get(1).map_or(0, |n| *n as usize);
        sum >= ENOUGH
    });
    match enough {
        Some(0) => Quality::Full,
        n => Quality::Step(n.unwrap_or(layers.len() - 1)),
    }
}

/// The part at (`x`, `y`) of the page drawn `full_width` wide, `width` × `height` pixels, as BGRA. `dark`: light letters on black.
#[allow(clippy::too_many_arguments)]
pub fn djvu_render(id: u32, page: u32, full_width: u32, full_height: u32, x: u32, y: u32, width: u32, height: u32, dark: bool) -> Result<Vec<u8>, String> {
    let d = doc(id)?;
    let p = d.file.page(page as usize).map_err(|e| e.to_string())?;
    let (w, h) = if sideways(p) { (full_height, full_width) } else { (full_width, full_height) };
    let look = RenderOptions::new(w.max(1), h.max(1)).with_permissive(true).with_mask_aa(true);
    let whole = (x, y, width, height) == (0, 0, full_width, full_height);
    let small = w * 2 < p.width() as u32;
    let mut ask = RenderRequest::new(look).quality(quality(p, small)).limits(Some(ResourceLimits::default().with_max_decoded_bytes(Some(MAX_DECODED))));
    if !whole {
        ask = ask.region(RenderRect { x, y, width, height }).cached(true);
    }
    let mut out = ask.pixmap(p).map_err(|e| e.to_string())?.data;
    // A page without a letters layer is a picture (a cover, a plate): it stays as it is.
    let dark = dark && [b"Sjbz", b"Smmr"].iter().any(|id| p.find_chunk(id).is_some());
    for px in out.chunks_exact_mut(4) {
        if dark {
            // Lightness turned over, hue kept.
            let turn = 255 - px[0].max(px[1]).max(px[2]) as i16 - px[0].min(px[1]).min(px[2]) as i16;
            px[..3].iter_mut().for_each(|c| *c = (*c as i16 + turn) as u8);
        }
        px.swap(0, 2);
    }
    Ok(out)
}

pub struct DjvuText {
    pub text: String,
    /// Left, top, right, bottom of each UTF-16 unit of `text`: points, y upwards, like a PDF's.
    pub boxes: Vec<f32>,
}

#[derive(Default)]
#[flutter_rust_bridge::frb(ignore)]
struct Words {
    /// Text, and the boxes of [DjvuText].
    out: (String, Vec<f32>),
    scale: f32,
    height: f32,
}

impl Words {
    fn add(&mut self, z: &TextZone) {
        // The smallest pieces with text: words mostly, letters or whole lines in some files.
        if z.children.is_empty() {
            let text = z.text.trim();
            let units = text.encode_utf16().count();
            if units == 0 {
                return;
            }
            let (r, s) = (&z.rect, self.scale);
            let (left, top) = (r.x as f32 * s, self.height - r.y as f32 * s);
            let (each, bottom) = (r.width as f32 * s / units as f32, top - r.height as f32 * s);
            self.out.0.push_str(text);
            for i in 0..units {
                self.out.1.extend([left + each * i as f32, top, left + each * (i + 1) as f32, bottom]);
            }
        } else {
            z.children.iter().for_each(|c| self.add(c));
        }
        match z.kind {
            TextZoneKind::Character => {}
            TextZoneKind::Word => self.gap(' '),
            _ => {
                if self.out.0.ends_with(' ') {
                    self.out.0.pop();
                    self.out.1.truncate(self.out.1.len() - 4);
                }
                self.gap('\n');
            }
        }
    }

    /// A space or line end after what was written last, without width.
    fn gap(&mut self, c: char) {
        if let [.., _, top, right, bottom] = self.out.1[..]
            && !self.out.0.ends_with([' ', '\n'])
        {
            self.out.0.push(c);
            self.out.1.extend([right, top, right, bottom]);
        }
    }
}

/// The page's own words; empty for a scan nobody ran text recognition on.
pub fn djvu_text(id: u32, page: u32) -> Result<DjvuText, String> {
    let d = doc(id)?;
    let p = d.file.page(page as usize).map_err(|e| e.to_string())?;
    let mut words = Words { scale: scale(p), height: shown(p).1 as f32 * scale(p), ..Default::default() };
    if let Some(layer) = p.text_layer().map_err(|e| e.to_string())? {
        let (w, h) = shown(p);
        let layer = layer.transform(p.width() as u32, p.height() as u32, p.rotation(), w, h);
        layer.zones.iter().for_each(|z| words.add(z));
    }
    Ok(DjvuText { text: words.out.0, boxes: words.out.1 })
}

pub struct DjvuLink {
    /// Left, top, right, bottom, like [DjvuText].
    pub area: Vec<f32>,
    /// A page of this book, from 0, or an address.
    pub page: Option<u32>,
    pub url: String,
}

pub fn djvu_links(id: u32, page: u32) -> Result<Vec<DjvuLink>, String> {
    let d = doc(id)?;
    let p = d.file.page(page as usize).map_err(|e| e.to_string())?;
    // ponytail: no links on pages the file stores turned; nobody has a contents page like that.
    if p.rotation() != Rotation::None {
        return Ok(Vec::new());
    }
    let s = scale(p);
    let areas = p.hyperlinks().unwrap_or_default();
    Ok(areas
        .into_iter()
        .filter_map(|a| {
            let (Shape::Rect(r) | Shape::Oval(r) | Shape::Text(r)) = a.shape else { return None };
            let to = d.target(&a.url, page);
            if to.is_none() && !a.url.starts_with("http") {
                return None;
            }
            // Areas count from the bottom of the page already.
            let (x, y) = (r.x as f32, r.y as f32);
            let area = [x, y + r.height as f32, x + r.width as f32, y].map(|v| v * s).to_vec();
            Some(DjvuLink { area, page: to, url: a.url })
        })
        .collect())
}

#[cfg(test)]
mod tests {
    use super::*;
    use djvu_rs::Bitmap;
    use djvu_rs::djvm::{DjvmSpool, DjvmStreamWriter};
    use djvu_rs::djvu_encode::{EncodeQuality, PageEncoder};
    use djvu_rs::text::{Rect, TextLayer};

    fn zone(kind: TextZoneKind, at: [u32; 4], text: &str, children: Vec<TextZone>) -> TextZone {
        TextZone { kind, rect: Rect { x: at[0], y: at[1], width: at[2], height: at[3] }, text: text.into(), children }
    }

    /// Lines of (word, x, y, width, height), in pixels from the top left.
    type Lines = Vec<Vec<(String, u32, u32, u32, u32)>>;

    fn layer(w: u32, h: u32, lines: &Lines) -> TextLayer {
        let mut text = String::new();
        let mut zones = Vec::new();
        for l in lines.iter().filter(|l| !l.is_empty()) {
            let words = l.iter().map(|(t, x, y, w, h)| zone(TextZoneKind::Word, [*x, *y, *w, *h], t, vec![])).collect();
            let line = l.iter().map(|w| w.0.as_str()).collect::<Vec<_>>().join(" ");
            let (a, b) = (&l[0], &l[l.len() - 1]);
            zones.push(zone(TextZoneKind::Line, [a.1, a.2, b.1 + b.3 - a.1, a.4], &line, words));
            text += &line;
            text.push('\n');
        }
        TextLayer { zones: vec![zone(TextZoneKind::Page, [0, 0, w, h], &text, zones)], text }
    }

    fn mark(title: &str, url: &str, children: Vec<DjVuBookmark>) -> DjVuBookmark {
        DjVuBookmark { title: title.into(), url: url.into(), children }
    }

    fn bundle(out: &std::path::Path, pages: &[Vec<u8>], times: usize, marks: &[DjVuBookmark]) {
        let mut w = DjvmStreamWriter::new(std::io::BufWriter::new(std::fs::File::create(out).unwrap()), DjvmSpool::TempFile).unwrap();
        for i in 0..pages.len() * times {
            w.add_component(&format!("p{:04}.djvu", i + 1), 1, &pages[i % pages.len()]).unwrap();
        }
        w.add_document_chunk(*b"NAVM", &djvu_rs::navm_encode::encode_navm(marks).unwrap()).unwrap();
        w.finish().unwrap();
    }

    /// A picture shown small (a cover) has its colours, also when the file keeps it in many thin layers.
    #[test]
    fn small_pictures_have_colour() {
        let (w, h) = (1200, 1600);
        let mut pm = djvu_rs::Pixmap::white(w, h);
        for (i, p) in pm.data.chunks_exact_mut(4).enumerate() {
            p[..3].copy_from_slice(if i as u32 / w < h / 2 { &[200, 30, 30] } else { &[30, 60, 200] });
        }
        let page = PageEncoder::from_pixmap(&pm).with_quality(EncodeQuality::Photo).encode().unwrap();
        let path = std::env::temp_dir().join(format!("djvu-small-{}.djvu", std::process::id()));
        bundle(&path, &[page], 1, &[mark("One", "#1", vec![])]);
        let f = djvu_open(path.display().to_string()).unwrap();
        for (fw, fh) in [(150, 200), (300, 400), (480, 640), (900, 1200)] {
            for height in [fh, fh - 1] {
                let d = djvu_render(f.id, 0, fw, fh, 0, 0, fw, height, false).unwrap();
                let at = |y: u32| &d[((y * fw + fw / 2) * 4) as usize..][..3]; // BGR
                let near = |a: &[u8], b: [u8; 3]| a.iter().zip(b).all(|(a, b)| a.abs_diff(b) < 25);
                assert!(near(at(fh / 4), [30, 30, 200]) && near(at(fh * 3 / 4), [200, 60, 30]), "{fw}: {:?} {:?}", at(fh / 4), at(fh * 3 / 4));
            }
        }
        djvu_close(f.id);
        std::fs::remove_file(path).unwrap();
    }

    #[test]
    fn pages_words_and_contents() {
        let (w, h) = (600, 900);
        let mut ink = Bitmap::new(w, h);
        for y in 90..150 {
            for x in 60..180 {
                ink.set(x, y, true);
            }
        }
        let lines: Lines = vec![vec![("Hi".into(), 60, 90, 120, 60), ("😀é".into(), 240, 90, 120, 60)], vec![("Next".into(), 60, 200, 80, 60)]];
        let page = PageEncoder::from_bitmap(&ink).with_dpi(150).with_text_layer(layer(w, h, &lines)).encode().unwrap();
        let dir = std::env::temp_dir().join(format!("djvu-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("a.djvu");
        bundle(&path, &[page], 3, &[mark("One", "#1", vec![mark("Inner", "#p0002.djvu", vec![])]), mark("Out", "#99", vec![]), mark("Three", "#3", vec![])]);

        let f = djvu_open(path.display().to_string()).unwrap();
        assert_eq!(f.sizes, [288.0, 432.0].repeat(3));
        let marks: Vec<_> = f.entries.iter().map(|e| (e.title.as_str(), e.page, e.depth)).collect();
        assert_eq!(marks, [("One", 0, 0), ("Inner", 1, 1), ("Three", 2, 0)]);

        // Half size: black where the ink is, white elsewhere; the same from a part, and turned over in the dark.
        let whole = djvu_render(f.id, 1, 300, 450, 0, 0, 300, 450, false).unwrap();
        let at = |d: &[u8], w: usize, x: usize, y: usize| d[(y * w + x) * 4];
        assert_eq!((whole.len(), at(&whole, 300, 60, 60), at(&whole, 300, 200, 60)), (300 * 450 * 4, 0, 255));
        let part = djvu_render(f.id, 1, 300, 450, 50, 40, 100, 50, false).unwrap();
        assert_eq!((at(&part, 100, 10, 20), at(&part, 100, 95, 20)), (0, 255));
        let dark = djvu_render(f.id, 1, 300, 450, 0, 0, 300, 450, true).unwrap();
        assert_eq!((at(&dark, 300, 60, 60), at(&dark, 300, 200, 60)), (255, 0));

        let t = djvu_text(f.id, 0).unwrap();
        assert_eq!(t.text, "Hi 😀é\nNext\n");
        assert_eq!(t.boxes.len(), t.text.encode_utf16().count() * 4);
        // Points, from the bottom: 60 px of 150 dpi is 28.8 pt.
        let near = |a: &[f32], b: [f32; 4]| a.iter().zip(b).all(|(a, b)| (a - b).abs() < 0.1);
        assert!(near(&t.boxes[..4], [28.8, 432.0 - 43.2, 57.6, 432.0 - 72.0]), "{:?}", &t.boxes[..4]);

        djvu_close(f.id);
        assert!(djvu_text(f.id, 0).is_err());

        // Cut short or scrambled: an error or a poor page, never a crash.
        let good = std::fs::read(&path).unwrap();
        for k in 1..40 {
            let mut bad = good.clone();
            if k % 2 == 0 {
                bad.truncate(good.len() * k / 40);
            } else {
                (0..k).for_each(|i| bad[20 + (i * 7919 + k * 104_729) % (good.len() - 20)] ^= 0x5a);
            }
            std::fs::write(dir.join("b.djvu"), bad).unwrap();
            if let Ok(f) = djvu_open(dir.join("b.djvu").display().to_string()) {
                for p in 0..(f.sizes.len() as u32 / 2).min(3) {
                    let _ = (djvu_render(f.id, p, 60, 90, 0, 0, 60, 90, false), djvu_text(f.id, p), djvu_links(f.id, p));
                }
                djvu_close(f.id);
            }
        }
        std::fs::remove_dir_all(&dir).unwrap();
    }

    /// Test files for the phone, from pages tools/make_test_books.py drew:
    /// `PAGES=<folder> OUT=<file> TIMES=<n> cargo test -p bt_ffi make_djvu -- --ignored`
    #[test]
    #[ignore = "makes files"]
    fn make_djvu() {
        let var = |n: &str| std::env::var(n).unwrap();
        let mut files: Vec<_> = std::fs::read_dir(var("PAGES")).unwrap().map(|e| e.unwrap().path()).collect();
        files.retain(|f| f.extension().is_some_and(|e| e == "ppm"));
        files.sort();
        let page = |f: &std::path::PathBuf| {
            // Written by us: "P6\n<w> <h>\n255\n" and RGB.
            let raw = std::fs::read(f).unwrap();
            let mut head = raw.splitn(4, |b| *b == b'\n');
            head.next();
            let size: Vec<u32> = std::str::from_utf8(head.next().unwrap()).unwrap().split(' ').map(|n| n.parse().unwrap()).collect();
            head.next();
            let (rgb, w, h) = (head.next().unwrap(), size[0], size[1]);
            let words: Lines = serde_json::from_slice(&std::fs::read(f.with_extension("json")).unwrap()).unwrap();
            let gray = rgb.chunks(3).all(|p| p[0] == p[1] && p[1] == p[2]);
            if gray {
                let mut ink = Bitmap::new(w, h);
                for (i, p) in rgb.chunks(3).enumerate() {
                    ink.set(i as u32 % w, i as u32 / w, p[0] < 128);
                }
                return PageEncoder::from_bitmap(&ink).with_text_layer(layer(w, h, &words)).encode().unwrap();
            }
            let mut pm = djvu_rs::Pixmap::white(w, h);
            pm.data.chunks_exact_mut(4).zip(rgb.chunks(3)).for_each(|(d, s)| d[..3].copy_from_slice(s));
            let q = if words.is_empty() { EncodeQuality::Photo } else { EncodeQuality::Quality };
            PageEncoder::from_pixmap(&pm).with_quality(q).with_text_layer(layer(w, h, &words)).encode().unwrap()
        };
        let pages: Vec<Vec<u8>> = std::thread::scope(|s| {
            let jobs: Vec<_> = files.iter().map(|f| s.spawn(move || page(f))).collect();
            jobs.into_iter().map(|j| j.join().unwrap()).collect()
        });
        let times: usize = var("TIMES").parse().unwrap();
        let marks: Vec<_> = (0..pages.len() * times / 10).map(|i| mark(&format!("Chapter {}", i + 1), &format!("#{}", i * 10 + 1), vec![])).collect();
        bundle(std::path::Path::new(&var("OUT")), &pages, times, &marks);
    }
}
