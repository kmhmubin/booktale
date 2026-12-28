//! Kindle books without DRM: MOBI 6 (.mobi, .prc, .azw), KF8 (.azw3), files holding both, and plain PalmDOC.
//!
//! All are a Palm database: a list of records. Record 0 has the headers, then come the compressed text, indexes and
//! pictures. MOBI 6 text is one HTML file cut by page breaks; KF8 text is XHTML files whose pieces are stored apart
//! and put back together by two indexes. Both give the contents list as positions in the text's bytes.

use std::collections::HashMap;
use std::io::{Read, Seek, SeekFrom};
use std::sync::LazyLock;

use regex::Regex;

use super::{BadBook, IMAGE, Keep, ParsedBook, chapter, html_paragraphs, picture_ext, split_untitled, tidy};

const NONE: u32 = u32::MAX;
/// Most text a book may unpack to: a damaged or hostile file must not fill the phone's memory.
const MAX_TEXT: usize = 256 << 20;
const MAX_RECORD: u64 = 64 << 20;

fn u16_at(b: &[u8], at: usize) -> usize {
    b.get(at..at + 2).map_or(0, |b| usize::from(u16::from_be_bytes([b[0], b[1]])))
}

fn u32_at(b: &[u8], at: usize) -> u32 {
    b.get(at..at + 4).map_or(0, |b| u32::from_be_bytes([b[0], b[1], b[2], b[3]]))
}

/// The first bytes of a file say whether it is a Palm database with a book in it.
pub fn is_mobi(head: &[u8]) -> bool {
    matches!(head.get(60..68), Some(b"BOOKMOBI" | b"TEXtREAd")) || is_kfx(head) || head.starts_with(b"TPZ")
}

fn is_kfx(head: &[u8]) -> bool {
    head.starts_with(b"CONT\x02") || head.starts_with(b"\xEADRMION\xEE")
}

/// The file's records, read when asked for: pictures make these files large.
struct Pdb<R> {
    file: R,
    /// Where each record starts, and the end of the last.
    offsets: Vec<u64>,
}

impl<R: Read + Seek> Pdb<R> {
    fn open(mut file: R) -> Result<Self, BadBook> {
        let len = file.seek(SeekFrom::End(0)).map_err(|_| BadBook::Damaged("can't read it"))?;
        let mut pdb = Pdb { file, offsets: vec![0, len] };
        let head = pdb.range(0, 78.min(len as usize)).ok_or(BadBook::NotBook)?;
        if is_kfx(&head) {
            return Err(BadBook::Kfx);
        }
        if head.starts_with(b"TPZ") {
            return Err(BadBook::Locked); // Topaz: always sold with DRM
        }
        if !is_mobi(&head) {
            return Err(BadBook::NotBook);
        }
        let n = u16_at(&head, 76);
        let list = pdb.range(78, n * 8).ok_or(BadBook::Damaged("it is cut short"))?;
        let mut offsets: Vec<u64> = (0..n).map(|i| u64::from(u32_at(&list, i * 8)).min(len)).collect();
        offsets.push(len);
        pdb.offsets = offsets;
        Ok(pdb)
    }

    fn range(&mut self, at: u64, len: usize) -> Option<Vec<u8>> {
        let mut out = vec![0; len];
        self.file.seek(SeekFrom::Start(at)).ok()?;
        self.file.read_exact(&mut out).ok()?;
        Some(out)
    }

    fn record(&mut self, i: usize) -> Option<Vec<u8>> {
        let (a, z) = (*self.offsets.get(i)?, *self.offsets.get(i + 1)?);
        let len = z.checked_sub(a).filter(|l| *l <= MAX_RECORD)?;
        self.range(a, len as usize)
    }
}

/// What record 0 of a book says.
struct Header {
    /// This book's record 0 in the file (a file can hold a MOBI 6 and a KF8 version).
    base: usize,
    compression: usize,
    text_records: usize,
    encryption: usize,
    utf8: bool,
    version: u32,
    /// Extra bytes at the end of text records, as flags.
    extra: u32,
    huff: (usize, usize),
    ncx: u32,
    fdst: u32,
    fragments: u32,
    skeletons: u32,
    first_image: u32,
    title: String,
    /// (type, value).
    exth: Vec<(u32, Vec<u8>)>,
}

impl Header {
    fn read(rec: &[u8], base: usize) -> Header {
        let mobi = rec.get(16..20) == Some(b"MOBI");
        let len = if mobi { u32_at(rec, 20) as usize } else { 0 };
        // A field past the header's own length isn't there.
        let field = |at: usize| if mobi && at + 4 <= 16 + len { u32_at(rec, at) } else { NONE };
        let utf8 = field(28) == 65001;
        let mut exth = Vec::new();
        let at = 16 + len;
        if mobi && field(128) != NONE && field(128) & 0x40 != 0 && rec.get(at..at + 4) == Some(b"EXTH") {
            let mut p = at + 12;
            for _ in 0..u32_at(rec, at + 8) {
                let size = u32_at(rec, p + 4) as usize;
                let Some(value) = rec.get(p + 8..p + size.max(8)) else { break };
                exth.push((u32_at(rec, p), value.to_vec()));
                p += size.max(8);
            }
        }
        let (from, size) = (u32_at(rec, 84) as usize, u32_at(rec, 88) as usize);
        let title = if mobi { rec.get(from..from.saturating_add(size)).map(|b| text(b, utf8)).unwrap_or_default() } else { String::new() };
        let version = field(36);
        Header {
            base,
            compression: u16_at(rec, 0),
            text_records: u16_at(rec, 8),
            encryption: u16_at(rec, 12),
            utf8,
            version,
            extra: Some(field(240)).filter(|f| *f != NONE).unwrap_or(0) & 0xFFFF,
            huff: (field(112) as usize, field(116) as usize),
            ncx: field(244),
            fdst: field(192),
            fragments: field(248),
            skeletons: field(252),
            first_image: field(108),
            title,
            exth,
        }
    }

    fn all(&self, kind: u32) -> impl Iterator<Item = String> + '_ {
        self.exth.iter().filter(move |(k, _)| *k == kind).map(|(_, v)| tidy(&unescape(&text(v, self.utf8)))).filter(|s| !s.is_empty())
    }

    fn number(&self, kind: u32) -> Option<u32> {
        self.exth.iter().find(|(k, v)| *k == kind && v.len() == 4).map(|(_, v)| u32_at(v, 0)).filter(|n| *n != NONE)
    }
}

fn text(b: &[u8], utf8: bool) -> String {
    if utf8 { String::from_utf8_lossy(b).into_owned() } else { encoding_rs::WINDOWS_1252.decode_without_bom_handling(b).0.into_owned() }
}

fn unescape(s: &str) -> String {
    s.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&apos;", "'").replace("&#39;", "'").replace("&amp;", "&")
}

/// The text record without the entries some files append to it.
fn trim(mut rec: &[u8], flags: u32) -> &[u8] {
    for bit in (1..16).rev() {
        if flags & (1 << bit) != 0 {
            // The entry's size, itself included, is at its end, read backwards 7 bits a byte.
            let mut size = 0usize;
            for (i, b) in rec.iter().rev().take(4).enumerate() {
                size |= usize::from(b & 0x7F) << (7 * i);
                if b & 0x80 != 0 {
                    break;
                }
            }
            rec = &rec[..rec.len().saturating_sub(size)];
        }
    }
    if flags & 1 != 0 {
        // A character cut by the record's end, given again in the next one.
        let size = rec.last().map_or(0, |b| usize::from(b & 3) + 1);
        rec = &rec[..rec.len().saturating_sub(size)];
    }
    rec
}

/// PalmDOC's LZ77.
fn palmdoc(rec: &[u8], out: &mut Vec<u8>) {
    let start = out.len();
    let mut i = 0;
    while let Some(&b) = rec.get(i) {
        i += 1;
        match b {
            0 | 9..=0x7F => out.push(b),
            1..=8 => {
                let end = (i + usize::from(b)).min(rec.len());
                out.extend_from_slice(&rec[i..end]);
                i = end;
            }
            0x80..=0xBF => {
                let Some(&next) = rec.get(i) else { break };
                i += 1;
                let pair = usize::from(b & 0x3F) << 8 | usize::from(next);
                let (back, len) = (pair >> 3, (pair & 7) + 3);
                if back == 0 || back > out.len() - start {
                    continue; // damaged
                }
                for _ in 0..len {
                    out.push(out[out.len() - back]);
                }
            }
            _ => out.extend([b' ', b ^ 0x80]),
        }
    }
}

/// HUFF/CDIC: Huffman codes for phrases, which can be made of other phrases.
struct Huff {
    /// By a code's first byte: its length, whether that settles it, and the highest code of that length.
    quick: Vec<(u32, bool, u64)>,
    min: [u64; 33],
    max: [u64; 33],
    /// The phrase, and whether it is plain already.
    phrases: Vec<(Vec<u8>, bool)>,
}

impl Huff {
    fn read<R: Read + Seek>(pdb: &mut Pdb<R>, at: usize, count: usize) -> Option<Huff> {
        let huff = pdb.record(at)?;
        if !huff.starts_with(b"HUFF") {
            return None;
        }
        let (quick_at, table_at) = (u32_at(&huff, 8) as usize, u32_at(&huff, 12) as usize);
        let top = |code: u32, len: u32| ((u64::from(code) + 1) << (32 - len)) - 1;
        let quick = (0..256)
            .map(|i| {
                let v = u32_at(&huff, quick_at + i * 4);
                let len = v & 0x1F;
                (len, v & 0x80 != 0, top(v >> 8, len))
            })
            .collect::<Vec<_>>();
        let (mut min, mut max) = ([0; 33], [0; 33]);
        for len in 1..=32u32 {
            let p = table_at + (len as usize - 1) * 8;
            min[len as usize] = u64::from(u32_at(&huff, p)) << (32 - len);
            max[len as usize] = top(u32_at(&huff, p + 4), len);
        }
        let mut phrases = Vec::new();
        for i in 1..count {
            let rec = pdb.record(at + i)?;
            if !rec.starts_with(b"CDIC") {
                return None;
            }
            let (total, bits) = (u32_at(&rec, 8) as usize, u32_at(&rec, 12).min(16));
            for n in 0..(1usize << bits).min(total.saturating_sub(phrases.len())) {
                let p = 16 + u16_at(&rec, 16 + n * 2);
                let len = u16_at(&rec, p);
                phrases.push((rec.get(p + 2..p + 2 + (len & 0x7FFF))?.to_vec(), len & 0x8000 != 0));
            }
        }
        Some(Huff { quick, min, max, phrases })
    }

    fn unpack(&mut self, rec: &[u8], out: &mut Vec<u8>, depth: u32) -> Option<()> {
        let total = rec.len() * 8;
        let mut at = 0; // in bits
        while at < total {
            // The next 32 bits, zeros past the end.
            let window = (0..5).fold(0u64, |w, i| w << 8 | u64::from(rec.get(at / 8 + i).copied().unwrap_or(0)));
            let code = window >> (8 - at % 8) & 0xFFFF_FFFF;
            let (mut len, settled, mut max) = self.quick[(code >> 24) as usize];
            if !settled {
                while len < 32 && code < self.min[len as usize] {
                    len += 1;
                }
                max = self.max[len as usize];
            }
            if len == 0 {
                return None;
            }
            at += len as usize;
            if at > total {
                break;
            }
            let n = (max.checked_sub(code)? >> (32 - len)) as usize;
            let (phrase, plain) = self.phrases.get(n)?;
            if *plain {
                out.extend_from_slice(phrase);
            } else {
                if depth > 32 {
                    return None;
                }
                let packed = phrase.clone();
                let mut full = Vec::new();
                self.unpack(&packed, &mut full, depth + 1)?;
                out.extend_from_slice(&full);
                self.phrases[n] = (full, true);
            }
            if out.len() > MAX_TEXT {
                return None;
            }
        }
        Some(())
    }
}

/// An index entry: its name and its tags' values.
type Entry = (Vec<u8>, HashMap<u8, Vec<u32>>);

fn varlen(b: &[u8], at: &mut usize) -> u32 {
    let mut v = 0u32;
    for _ in 0..4 {
        let Some(&x) = b.get(*at) else { break };
        *at += 1;
        v = v << 7 | u32::from(x & 0x7F);
        if x & 0x80 != 0 {
            break;
        }
    }
    v
}

/// An index (INDX records) and the strings its entries point into.
fn index<R: Read + Seek>(pdb: &mut Pdb<R>, at: usize) -> Option<(Vec<Entry>, Vec<Vec<u8>>)> {
    let head = pdb.record(at)?;
    if !head.starts_with(b"INDX") {
        return None;
    }
    let (count, strings) = (u32_at(&head, 24) as usize, u32_at(&head, 52) as usize);
    let tagx = head.get(u32_at(&head, 4) as usize..).filter(|t| t.starts_with(b"TAGX"))?;
    let controls = u32_at(tagx, 8) as usize;
    let tags: Vec<&[u8]> = tagx.get(12..u32_at(tagx, 4) as usize)?.chunks_exact(4).collect();
    let mut out = Vec::new();
    for i in 1..=count {
        let rec = pdb.record(at + i)?;
        let idxt = u32_at(&rec, 20) as usize;
        for n in 0..u32_at(&rec, 24) as usize {
            let start = u16_at(&rec, idxt + 4 + n * 2);
            let Some(&len) = rec.get(start) else { break };
            let name_end = start + 1 + usize::from(len);
            let Some(name) = rec.get(start + 1..name_end) else { break };
            let mut p = name_end + controls;
            // Which tags are there, and how many values (or bytes of values) each has.
            let mut control = name_end;
            let mut found: Vec<(u8, usize, Option<usize>, usize)> = Vec::new();
            for t in &tags {
                let (tag, per, mask, end) = (t[0], usize::from(t[1]), t[2], t[3]);
                if end == 1 {
                    control += 1;
                    continue;
                }
                let bits = rec.get(control).copied().unwrap_or(0) & mask;
                if bits == 0 {
                } else if bits == mask && mask.count_ones() > 1 {
                    found.push((tag, 0, Some(varlen(&rec, &mut p) as usize), per));
                } else {
                    found.push((tag, usize::from(bits >> mask.trailing_zeros()), None, per));
                }
            }
            let mut values: HashMap<u8, Vec<u32>> = HashMap::new();
            for (tag, times, bytes, per) in found {
                let list = values.entry(tag).or_default();
                match bytes {
                    Some(b) => {
                        let end = (p + b).min(rec.len());
                        while p < end {
                            list.push(varlen(&rec, &mut p));
                        }
                    }
                    None => (0..times * per).for_each(|_| list.push(varlen(&rec, &mut p))),
                }
            }
            out.push((name.to_vec(), values));
        }
    }
    let strings = (0..strings).filter_map(|i| pdb.record(at + 1 + count + i)).collect();
    Some((out, strings))
}

/// The string an index entry points at: which record in the high half, where in the low.
fn string(strings: &[Vec<u8>], at: u32, utf8: bool) -> Option<String> {
    let rec = strings.get((at >> 16) as usize)?;
    let mut p = (at & 0xFFFF) as usize;
    let len = varlen(rec, &mut p) as usize;
    Some(tidy(&unescape(&text(rec.get(p..p + len)?, utf8)))).filter(|s| !s.is_empty())
}

/// The book's whole text, unpacked.
fn unpack<R: Read + Seek>(pdb: &mut Pdb<R>, h: &Header) -> Result<Vec<u8>, BadBook> {
    let bad = BadBook::Damaged("its text can't be unpacked");
    let mut huff = match h.compression {
        1 | 2 => None,
        17480 => Some(Huff::read(pdb, h.base + h.huff.0, h.huff.1).ok_or(bad.clone())?),
        _ => return Err(bad),
    };
    let mut out = Vec::new();
    for i in 1..=h.text_records {
        let Some(rec) = pdb.record(h.base + i) else {
            // Cut short: what is there can still be read.
            if out.is_empty() { return Err(bad) } else { break };
        };
        let rec = trim(&rec, h.extra);
        match &mut huff {
            Some(huff) => huff.unpack(rec, &mut out, 0).ok_or(bad.clone())?,
            None if h.compression == 2 => palmdoc(rec, &mut out),
            None => out.extend_from_slice(rec),
        }
        if out.len() > MAX_TEXT {
            return Err(bad);
        }
    }
    Ok(out)
}

/// Text in reading order, with where its files start and the contents list (position, title).
struct Text {
    bytes: Vec<u8>,
    breaks: Vec<usize>,
    toc: Vec<(usize, String)>,
}

/// The contents list; `place` turns an entry's values into a position.
fn contents<R: Read + Seek>(pdb: &mut Pdb<R>, h: &Header, place: impl Fn(&HashMap<u8, Vec<u32>>) -> Option<usize>) -> Vec<(usize, String)> {
    if h.ncx == NONE {
        return Vec::new();
    }
    let Some((entries, strings)) = index(pdb, h.base + h.ncx as usize) else { return Vec::new() };
    entries.iter().filter_map(|(_, v)| Some((place(v)?, string(&strings, *v.get(&3)?.first()?, h.utf8)?))).collect()
}

fn kf8_text<R: Read + Seek>(pdb: &mut Pdb<R>, h: &Header) -> Result<Text, BadBook> {
    let raw = unpack(pdb, h)?;
    let first = |v: &HashMap<u8, Vec<u32>>, tag: u8, i: usize| v.get(&tag).and_then(|l| l.get(i)).map(|n| *n as usize);
    // The first flow is the text; styles and drawings follow it.
    let mut end = raw.len();
    if h.fdst != NONE
        && let Some(f) = pdb.record(h.base + h.fdst as usize).filter(|f| f.starts_with(b"FDST"))
    {
        end = (u32_at(&f, 16) as usize).clamp(1, raw.len().max(1));
    }
    let raw = raw.get(..end).unwrap_or(&raw);
    let whole = |breaks| Text { bytes: raw.to_vec(), breaks, toc: Vec::new() };
    if h.skeletons == NONE || h.fragments == NONE {
        return Ok(whole(vec![0]));
    }
    let Some((skeletons, _)) = index(pdb, h.base + h.skeletons as usize) else { return Ok(whole(vec![0])) };
    let fragments = index(pdb, h.base + h.fragments as usize).map(|(f, _)| f).unwrap_or_default();
    let insert = |i: usize| fragments.get(i).and_then(|(name, _)| std::str::from_utf8(name).ok()?.trim_matches('\0').parse::<usize>().ok());

    // Each file: a skeleton, then its fragments, which go into it at their insert positions.
    let mut bytes = Vec::with_capacity(raw.len());
    let mut breaks = Vec::new();
    let mut n = 0;
    for (_, v) in &skeletons {
        let (Some(count), Some(start), Some(len)) = (first(v, 1, 0), first(v, 6, 0), first(v, 6, 1)) else { continue };
        let mut at = start.saturating_add(len);
        let Some(skeleton) = raw.get(start..at) else { break };
        let mut file = skeleton.to_vec();
        for i in n..n + count {
            let Some(len) = fragments.get(i).and_then(|(_, v)| first(v, 6, 1)) else { break };
            let Some(piece) = raw.get(at..at.saturating_add(len)) else { break };
            let to = insert(i).unwrap_or(0).saturating_sub(start).min(file.len());
            file.splice(to..to, piece.iter().copied());
            at += len;
        }
        n += count;
        breaks.push(bytes.len());
        bytes.extend(file);
    }
    if bytes.is_empty() {
        return Ok(whole(vec![0]));
    }
    let toc = contents(pdb, h, |v| match (first(v, 6, 0), first(v, 6, 1)) {
        (Some(fragment), Some(offset)) => Some(insert(fragment)? + offset),
        _ => first(v, 1, 0),
    });
    Ok(Text { bytes, breaks, toc })
}

static BREAK: LazyLock<regex::bytes::Regex> = LazyLock::new(|| regex::bytes::Regex::new(r"(?i)<\s*/?\s*mbp:pagebreak[^>]*>").unwrap());
static TOC_REF: LazyLock<regex::bytes::Regex> =
    LazyLock::new(|| regex::bytes::Regex::new(r#"(?i)<reference\b[^>]*?type\s*=\s*["']?toc\b[^>]*?>"#).unwrap());
static FILEPOS: LazyLock<regex::bytes::Regex> = LazyLock::new(|| regex::bytes::Regex::new(r#"(?i)filepos\s*=\s*["']?0*(\d{1,10})"#).unwrap());
static LINK: LazyLock<regex::bytes::Regex> =
    LazyLock::new(|| regex::bytes::Regex::new(r#"(?is)<a\b[^>]*?filepos\s*=\s*["']?0*(\d{1,10})["']?[^>]*>(.*?)</a>"#).unwrap());

fn mobi6_text<R: Read + Seek>(pdb: &mut Pdb<R>, h: &Header) -> Result<Text, BadBook> {
    let bytes = unpack(pdb, h)?;
    let mut breaks = vec![0];
    breaks.extend(BREAK.find_iter(&bytes).map(|m| m.end()));
    let mut toc = contents(pdb, h, |v| v.get(&1)?.first().map(|p| *p as usize));
    if toc.len() < 2 {
        // Older files only have a contents page: its links, from where the guide says it starts to its page's end.
        let at = TOC_REF.find(&bytes).and_then(|m| FILEPOS.captures(m.as_bytes())).and_then(|c| number(&c[1]));
        if let Some(page) = at.and_then(|at| bytes.get(at..)) {
            let page = &page[..BREAK.find(page).filter(|m| m.start() > 0).map_or(page.len(), |m| m.start())];
            toc = LINK
                .captures_iter(page)
                .filter_map(|c| {
                    let title = html_paragraphs(&text(&c[2], h.utf8)).into_iter().map(|(_, t)| t).filter(|t| !t.starts_with(IMAGE)).collect::<Vec<_>>();
                    Some((number(&c[1])?, title.join(" "))).filter(|(_, t)| !t.is_empty())
                })
                .collect();
        }
    }
    Ok(Text { bytes, breaks, toc })
}

fn number(digits: &[u8]) -> Option<usize> {
    std::str::from_utf8(digits).ok()?.parse().ok()
}

/// `<img recindex="00012">` (MOBI 6) and `src="kindle:embed:000C?mime=image/jpeg"` (KF8, base 32): picture n, from 1.
static PICTURE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r#"(?i)(?:\brecindex\s*=\s*["']?0*(\d{1,6})["']?|\b(?:xlink:)?(?:src|href)\s*=\s*["']kindle:embed:([0-9a-v]{1,8})[^"']*["'])"#).unwrap()
});

pub fn read_mobi<R: Read + Seek>(file: R, keep: &mut Keep) -> Result<ParsedBook, BadBook> {
    let mut pdb = Pdb::open(file)?;
    let first = pdb.record(0).ok_or(BadBook::Damaged("it is cut short"))?;
    let mut h = Header::read(&first, 0);
    let pictures_at = h.first_image;
    let mut meta = None;
    // A file with both versions says where the KF8 one starts: it is the better of the two. Its pictures are the
    // first one's.
    if h.version < 8
        && let Some(at) = h.number(121).map(|n| n as usize)
        && let Some(rec) = pdb.record(at).filter(|r| r.get(16..20) == Some(b"MOBI"))
    {
        meta = Some(std::mem::replace(&mut h, Header::read(&rec, at)));
    }
    if h.encryption != 0 {
        return Err(BadBook::Locked);
    }
    let kf8 = h.version == 8;
    let text_of = if kf8 { kf8_text(&mut pdb, &h) } else { mobi6_text(&mut pdb, &h) };
    let Text { bytes, breaks, mut toc } = match (text_of, &meta) {
        (Ok(t), _) => t,
        // The other version may be whole.
        (Err(_), Some(old)) if old.encryption == 0 => mobi6_text(&mut pdb, old)?,
        (Err(e), _) => return Err(e),
    };
    let info = |f: &dyn Fn(&Header) -> Option<String>| f(&h).or_else(|| meta.as_ref().and_then(f));
    let title = info(&|h| h.all(503).next()).or_else(|| info(&|h| Some(tidy(&unescape(&h.title))).filter(|t| !t.is_empty())));
    let author = info(&|h| Some(h.all(100).collect::<Vec<_>>().join(", ")).filter(|a| !a.is_empty()));
    let language = info(&|h| h.all(524).next());

    let pictures_at = [pictures_at, h.first_image].into_iter().find(|n| *n != NONE && *n != 0);
    let mut picture = |n: usize| -> Option<Vec<u8>> {
        let bytes = pdb.record(pictures_at? as usize + n)?;
        picture_ext(&bytes).map(|_| bytes)
    };
    let number = |kind| h.number(kind).or_else(|| meta.as_ref()?.number(kind));
    let cover_at = number(201);
    // The thumbnail, when the cover itself is missing.
    let cover = [cover_at, number(202)].into_iter().flatten().find_map(|n| {
        let b = picture(n as usize)?;
        let ext = picture_ext(&b)?.to_owned();
        Some((b, ext))
    });

    // Plain PalmDOC can be plain text.
    let utf8 = h.utf8;
    if h.version == NONE && !bytes.windows(3).any(|w| w.eq_ignore_ascii_case(b"<p>") || w.eq_ignore_ascii_case(b"<p ")) {
        let chapters = super::parse_txt(&bytes);
        return Ok(ParsedBook { title: title.or_else(|| palm_name(&mut pdb)), author, language, cover, images: Vec::new(), chapters });
    }

    // Cut where the contents list points, else at the page breaks. A position can fall inside a tag.
    toc.retain(|(at, _)| *at < bytes.len());
    toc.sort_by_key(|(at, _)| *at);
    let mut cuts: Vec<(usize, Option<String>)> = Vec::new();
    let tag_start = |at: usize| {
        let open = bytes[..at].iter().rposition(|b| matches!(b, b'<' | b'>'));
        open.filter(|o| bytes[*o] == b'<').unwrap_or(at)
    };
    if toc.len() > 1 {
        cuts.push((0, None));
        for (at, title) in toc {
            let at = tag_start(at);
            match cuts.last_mut() {
                Some((prev, name)) if *prev == at => *name = Some(name.take().unwrap_or(title)),
                _ => cuts.push((at, Some(title))),
            }
        }
    } else {
        cuts.extend(breaks.into_iter().map(|b| (b, None)));
    }
    cuts.dedup_by_key(|(at, _)| *at);

    let mut kept: HashMap<usize, Option<String>> = HashMap::new();
    let mut groups = Vec::new();
    let ends: Vec<usize> = cuts.iter().skip(1).map(|(at, _)| *at).chain([bytes.len()]).collect();
    let spans: Vec<(usize, usize)> = cuts.iter().zip(ends).map(|((start, _), end)| (*start, end)).collect();
    let read_span = |&(start, end): &(usize, usize)| {
        let piece = BREAK.replace_all(&bytes[start..end], &b"<hr>"[..]);
        let html = text(&piece, utf8);
        let html = PICTURE.replace_all(&html, |c: &regex::Captures| {
            let n = c.get(1).map_or_else(|| usize::from_str_radix(&c[2], 32).ok(), |d| d.as_str().parse().ok());
            format!("src=\"{}\"", n.unwrap_or(0))
        });
        html_paragraphs(&html)
    };
    let mut read_spans = spans.chunks(super::BATCH).flat_map(|b| super::side_by_side(b, read_span));
    for (_, title) in cuts {
        let mut paras = Vec::new();
        for (heading, p) in read_spans.next().unwrap_or_default() {
            let Some(src) = p.strip_prefix(IMAGE) else {
                paras.push((heading, p));
                continue;
            };
            let Some(n) = src.parse::<usize>().ok().and_then(|n| n.checked_sub(1)) else { continue };
            if Some(n) == cover_at.map(|c| c as usize) {
                continue; // it is on the shelf, not a page
            }
            if !kept.contains_key(&n) {
                let name = picture(n).and_then(|b| {
                    let name = format!("img/{n}.{}", picture_ext(&b)?);
                    keep(name.clone(), b);
                    Some(name)
                });
                kept.insert(n, name);
            }
            if let Some(name) = &kept[&n] {
                paras.push((false, format!("{IMAGE}{name}")));
            }
        }
        // MOBI 6 has no heading tags to speak of: the chapter's name is a large bold line.
        if let (Some(t), Some((heading, p))) = (&title, paras.iter_mut().find(|(_, p)| !p.starts_with(IMAGE))) {
            *heading |= t.to_lowercase().starts_with(&p.to_lowercase());
        }
        if !paras.is_empty() {
            groups.push((title, paras));
        }
    }
    let chapters = if groups.len() == 1 && groups[0].0.is_some() {
        groups.into_iter().map(|(t, p)| chapter(t.unwrap(), p)).collect()
    } else {
        split_untitled(groups)
    };
    Ok(ParsedBook { title: title.or_else(|| palm_name(&mut pdb)), author, language, cover, images: Vec::new(), chapters })
}

/// The database's own name: all a plain PalmDOC has for a title.
fn palm_name<R: Read + Seek>(pdb: &mut Pdb<R>) -> Option<String> {
    let name = pdb.range(0, 32)?;
    let name = text(&name[..name.iter().position(|b| *b == 0).unwrap_or(32)], false);
    Some(tidy(&name.replace('_', " "))).filter(|n| !n.is_empty())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::ReaderBlock;

    const PNG: &[u8] = b"\x89PNG\r\n\x1a\nrest";

    fn pdb(kind: &[u8; 8], records: &[Vec<u8>]) -> Vec<u8> {
        let mut out = b"A_Palm_Name\0".to_vec();
        out.resize(60, 0);
        out.extend(kind);
        out.extend([0; 8]);
        out.extend((records.len() as u16).to_be_bytes());
        let mut at = 78 + records.len() * 8;
        for r in records {
            out.extend((at as u32).to_be_bytes());
            out.extend([0; 4]);
            at += r.len();
        }
        records.iter().for_each(|r| out.extend(r));
        out
    }

    struct Head<'a> {
        compression: u16,
        texts: u16,
        encryption: u16,
        version: u32,
        /// (offset in record 0, value).
        fields: &'a [(usize, u32)],
        exth: &'a [(u32, &'a [u8])],
    }

    fn head(h: Head) -> Vec<u8> {
        let mut r = vec![0u8; 16 + 264];
        r[0..2].copy_from_slice(&h.compression.to_be_bytes());
        r[8..10].copy_from_slice(&h.texts.to_be_bytes());
        r[12..14].copy_from_slice(&h.encryption.to_be_bytes());
        r[16..20].copy_from_slice(b"MOBI");
        for (at, v) in [(20, 264), (28, 65001), (36, h.version), (108, NONE), (128, 0x40), (192, NONE), (240, 0), (244, NONE), (248, NONE), (252, NONE)]
            .iter()
            .chain(h.fields)
        {
            r[*at..at + 4].copy_from_slice(&v.to_be_bytes());
        }
        r.extend(b"EXTH\0\0\0\0");
        r.extend((h.exth.len() as u32).to_be_bytes());
        for (k, v) in h.exth {
            r.extend(k.to_be_bytes());
            r.extend((v.len() as u32 + 8).to_be_bytes());
            r.extend(*v);
        }
        r
    }

    fn read(bytes: &[u8]) -> Result<(ParsedBook, Vec<String>), BadBook> {
        let mut kept = Vec::new();
        read_mobi(std::io::Cursor::new(bytes), &mut |n, _| kept.push(n)).map(|b| (b, kept))
    }

    fn words(b: &ParsedBook, i: usize) -> Vec<String> {
        let text = |b: &'_ ReaderBlock| -> String {
            match b {
                ReaderBlock::Heading { text } | ReaderBlock::Paragraph { text, .. } => text.clone(),
                ReaderBlock::Image { path } => path.clone(),
            }
        };
        b.chapters[i].blocks.iter().map(text).collect()
    }

    #[test]
    fn contents_page_pictures_and_cover_of_an_old_mobi() {
        let make = |a: usize, b: usize, toc: usize| {
            format!(
                "<html><head><guide><reference type=\"toc\" title=\"x\" filepos={toc:010} /></guide></head><body>\
                 <p><font size=5>One</font></p><p>Caf\u{e9}.</p><img recindex=\"00002\"/><img recindex=\"00001\"/><mbp:pagebreak/>\
                 <p>Two</p><p>End.</p><mbp:pagebreak/><p>Contents</p><a filepos={a:010}>One</a><br/><a filepos={b:010}>Two</a></body></html>"
            )
        };
        let t = make(0, 0, 0);
        let t = make(t.find("<p><font").unwrap(), t.find("<p>Two").unwrap(), t.find("<p>Contents").unwrap());
        // Two text records, the first with a 3-byte entry and a cut character's flag byte at its end.
        let (x, y) = t.as_bytes().split_at(200);
        let (mut x, mut y) = (x.to_vec(), y.to_vec());
        x.extend([0, 7, 7, 0x83]);
        y.extend([0, 7, 7, 0x83]);
        let h = head(Head { compression: 1, texts: 2, encryption: 0, version: 6, fields: &[(108, 3), (240, 3)], exth: &[(100, b"Ann"), (100, b"Bob &amp; Co"), (503, b"Old"), (201, &[0, 0, 0, 0])] });
        let (b, kept) = read(&pdb(b"BOOKMOBI", &[h, x, y, PNG.to_vec(), PNG.to_vec()])).unwrap();
        assert_eq!((b.title.as_deref(), b.author.as_deref()), (Some("Old"), Some("Ann, Bob & Co")));
        assert_eq!(b.chapters.iter().map(|c| c.title.as_str()).collect::<Vec<_>>(), ["One", "Two"]);
        assert_eq!(words(&b, 0), ["One", "Café.", "img/1.png"], "the cover isn't a page");
        assert_eq!(b.chapters[0].blocks[0], ReaderBlock::Heading { text: "One".into() });
        assert_eq!((kept, b.cover), (vec!["img/1.png".to_owned()], Some((PNG.to_vec(), "png".into()))));
    }

    /// One file with both versions, the KF8 one packed with Huffman codes: byte b is phrase 255 - b, and phrase 254
    /// (byte 1) is made of others.
    #[test]
    fn both_versions_in_one_file_and_huffman_text() {
        let mut huff = b"HUFF\0\0\0\x18".to_vec();
        huff.extend([24u32, 24 + 1024].iter().flat_map(|n| n.to_be_bytes()));
        huff.resize(24, 0);
        (0..256).for_each(|_| huff.extend((255u32 << 8 | 0x80 | 8).to_be_bytes()));
        huff.resize(huff.len() + 256, 0);
        let mut cdic = b"CDIC\0\0\0\x10".to_vec();
        cdic.extend([256u32, 8].iter().flat_map(|n| n.to_be_bytes()));
        let phrases: Vec<Vec<u8>> = (0..256)
            .map(|n| if n == 254 { [&[0, 5][..], b"again"].concat() } else { vec![0x80, 1, 255 - n as u8] })
            .collect();
        let mut at = 512;
        for p in &phrases {
            cdic.extend((at as u16).to_be_bytes());
            at += p.len();
        }
        cdic.extend(phrases.concat());
        let text = b"<html><body><h1>New</h1><p>Yes \x01.</p><img src=\"kindle:embed:0001?mime=image/png\"/></body></html>".to_vec();
        let old = head(Head { compression: 1, texts: 1, encryption: 0, version: 6, fields: &[(108, 2)], exth: &[(121, &[0, 0, 0, 4]), (503, b"Both")] });
        let new = head(Head { compression: 17480, texts: 1, encryption: 0, version: 8, fields: &[(112, 2), (116, 2)], exth: &[] });
        let file = pdb(b"BOOKMOBI", &[old, b"<p>Old</p>".to_vec(), PNG.to_vec(), b"BOUNDARY".to_vec(), new, text, huff, cdic]);
        let (b, _) = read(&file).unwrap();
        assert_eq!(b.title.as_deref(), Some("Both"));
        assert_eq!(words(&b, 0), ["New", "Yes again.", "img/0.png"]);
        // Every cut and every damaged byte is an answer, never a crash.
        for n in (0..file.len()).step_by(7) {
            let _ = read(&file[..n]);
            let mut bad = file.clone();
            bad[n] ^= 0xFF;
            let _ = read(&bad);
        }
    }

    #[test]
    fn locked_plain_and_other_files() {
        let h = |encryption| head(Head { compression: 1, texts: 1, encryption, version: 6, fields: &[], exth: &[] });
        assert_eq!(read(&pdb(b"BOOKMOBI", &[h(2), b"xx".to_vec()])).unwrap_err(), BadBook::Locked);
        let mut plain = vec![0u8; 16];
        plain[1] = 2;
        plain[9] = 1;
        // "Hi " + "ho ho": LZ77 pair (3 back, 3 long) and a space packed with its letter.
        let (b, _) = read(&pdb(b"TEXtREAd", &[plain, b"Hi\xE8o ho\x80\x18.".to_vec()])).unwrap();
        assert_eq!(b.title.as_deref(), Some("A Palm Name"));
        assert_eq!(words(&b, 0), ["Hi ho ho ho."]);
        assert_eq!(read(b"\xEADRMION\xEE and more").unwrap_err(), BadBook::Kfx);
        assert_eq!(read(&[0; 100]).unwrap_err(), BadBook::NotBook);
    }

    /// What the app makes of any book file: `BOOK=<file> cargo test -p bt-core dump_book -- --ignored --nocapture`.
    #[test]
    #[ignore]
    fn dump_book() {
        let path = std::env::var("BOOK").unwrap();
        let t = std::time::Instant::now();
        let file = std::fs::File::open(&path).unwrap();
        let head = std::fs::read(&path).unwrap();
        let mut kept = Vec::new();
        let mut keep = |n: String, b: Vec<u8>| kept.push((n, b.len()));
        let b = if is_mobi(&head) {
            read_mobi(std::io::BufReader::new(file), &mut keep).map_err(|e| e.to_string())
        } else if head.starts_with(b"PK") {
            crate::formats::read_epub(std::io::BufReader::new(file), &mut keep).map_err(|e| e.to_string())
        } else {
            crate::formats::read_fb2(head, &mut keep).map_err(|e| e.to_string())
        };
        let b = match b {
            Ok(b) => b,
            Err(e) => return println!("{path}: ERROR {e}"),
        };
        println!("{path}: {:?}\n{:?} by {:?} [{:?}] cover {:?}", t.elapsed(), b.title, b.author, b.language, b.cover.map(|(c, e)| (c.len(), e)));
        println!("{} chapters, {} words, {} pictures", b.chapters.len(), b.chapters.iter().map(|c| c.word_count).sum::<u32>(), kept.len());
        let many = std::env::var("ALL").is_ok();
        for c in b.chapters.iter().take(if many { 10_000 } else { 12 }) {
            println!("== {} ({} words)", c.title, c.word_count);
            for b in c.blocks.iter().take(if many { 40 } else { 4 }) {
                println!("   {}", format!("{b:?}").chars().take(150).collect::<String>());
            }
        }
    }
}
