//! English text to Misaki phonemes, the alphabet Kokoro v1.0 was trained on. No espeak-ng (GPL): the Misaki
//! dictionary that ships with the model, then word endings, then a tiny one-layer BART (PeterReid's
//! graphemes_to_phonemes_en_us / _gb, Apache-2.0) for words no dictionary has, which in novels means names.

use std::borrow::Cow;
use std::collections::HashMap;
use std::fs;
use std::path::Path;
use std::sync::LazyLock;

use regex::Regex;

const VOWELS: &str = "AIOQWYaiuæɑɒɔəɛɜɪʊʌᵻ";

pub struct G2p {
    british: bool,
    lexicon: Lexicon,
    net: Net,
}

impl G2p {
    /// `dir` is the installed Kokoro folder (see local_tts.rs).
    pub fn load(dir: &Path, british: bool) -> Result<Self, String> {
        let r = if british { "gb" } else { "us" };
        let text = fs::read_to_string(dir.join(format!("lexicon-{r}-en.txt"))).map_err(|e| e.to_string())?;
        let net = Net::load(&dir.join(format!("g2p-{r}.safetensors")), &dir.join(format!("g2p-{r}.json")))?;
        Ok(Self { british, lexicon: Lexicon::new(text), net })
    }

    /// The phonemes of `text`, punctuation kept (Kokoro reads its pauses from it). Empty when there's nothing to say.
    pub fn phonemes(&self, text: &str) -> String {
        static TOKEN: LazyLock<Regex> =
            LazyLock::new(|| Regex::new(r#"\p{L}+(?:'\p{L}+)*'?|\.{3}|[-–—…]|[.,!?;:"“”()]|\s+"#).unwrap());
        let text = normalize(text);
        let mut out: Vec<Cow<str>> = Vec::new();
        // Right to left: "the", "a" and "to" depend on the sound that follows.
        let mut next: Option<char> = None;
        let mut spoken = false;
        for t in TOKEN.find_iter(&text).map(|m| m.as_str()).collect::<Vec<_>>().into_iter().rev() {
            let first = t.chars().next().unwrap_or(' ');
            if first.is_alphabetic() {
                let before_vowel = next.is_some_and(is_vowel);
                let p: Cow<str> = match t.to_lowercase().as_str() {
                    "the" => if before_vowel { "ði" } else { "ðə" }.into(),
                    "to" => if before_vowel { "tʊ" } else { "tə" }.into(),
                    "a" => "ɐ".into(),
                    "i" if t == "I" => "ˌI".into(),
                    _ => self.word(t).into(),
                };
                next = p.chars().find(|c| !matches!(c, 'ˈ' | 'ˌ'));
                spoken |= next.is_some();
                out.push(p);
            } else {
                let p = match t {
                    "..." => "…",
                    "-" => " ",
                    "–" => "—",
                    _ if first.is_whitespace() => " ",
                    _ => t,
                };
                if p != " " {
                    next = None;
                }
                out.push(p.into());
            }
        }
        if !spoken {
            return String::new();
        }
        let joined: String = out.iter().rev().map(|p| p.as_ref()).collect();
        joined.split_whitespace().collect::<Vec<_>>().join(" ")
    }

    fn word(&self, w: &str) -> String {
        let l = w.to_lowercase();
        if let Some(p) = self.lexicon.get(&l) {
            return p;
        }
        if let Some(stem) = l.strip_suffix('\'') {
            // A closing quote, or the possessive of a word in s, which sounds like the word itself.
            return self.word(stem);
        }
        type Ending = fn(&G2p, String) -> String;
        let mut tries: Vec<(String, Ending)> = Vec::new();
        if let Some(stem) = l.strip_suffix("'s") {
            tries.push((stem.into(), G2p::plural));
        } else if l.ends_with('s') && !l.ends_with("ss") && l.chars().count() > 3 {
            tries.push((l[..l.len() - 1].into(), G2p::plural));
            if let Some(stem) = l.strip_suffix("es") {
                tries.push((stem.into(), G2p::plural));
            }
            if let Some(stem) = l.strip_suffix("ies") {
                tries.push((format!("{stem}y"), G2p::plural));
            }
        }
        if let Some(stem) = l.strip_suffix("ed").filter(|s| s.chars().count() > 2) {
            tries.push((format!("{stem}e"), G2p::past));
            tries.push((stem.into(), G2p::past));
            tries.extend(undouble(stem).map(|s| (s, G2p::past as Ending)));
        }
        if let Some(stem) = l.strip_suffix("ing").filter(|s| s.chars().count() > 2) {
            tries.push((stem.into(), G2p::gerund));
            tries.push((format!("{stem}e"), G2p::gerund));
            tries.extend(undouble(stem).map(|s| (s, G2p::gerund as Ending)));
        }
        for (stem, ending) in tries {
            if let Some(p) = self.lexicon.get(&stem) {
                return ending(self, p);
            }
        }
        let letters = w.chars().count();
        if (2..=4).contains(&letters) && w.chars().all(|c| c.is_ascii_uppercase()) {
            // Initials: each letter's name, stressed on the last.
            let names: Vec<String> = w.chars().map(|c| self.letter(c)).collect();
            let (last, rest) = names.split_last().unwrap();
            return rest.concat().replace('ˈ', "ˌ") + last;
        }
        if let Some(stem) = l.strip_suffix("'s") {
            return self.plural(self.word(stem));
        }
        self.net.say(&l)
    }

    fn letter(&self, c: char) -> String {
        match c {
            'A' => "ˈA".into(), // the dictionary's "a" is the article
            _ => self.lexicon.get(&c.to_lowercase().to_string()).unwrap_or_default(),
        }
    }

    fn plural(&self, p: String) -> String {
        let end = match p.chars().last() {
            None => "",
            Some(c) if "ptkfθ".contains(c) => "s",
            Some(c) if "szʃʒʧʤ".contains(c) => if self.british { "ɪz" } else { "ᵻz" },
            _ => "z",
        };
        p + end
    }

    fn past(&self, mut p: String) -> String {
        let after_vowel = p.chars().rev().nth(1).is_some_and(is_vowel);
        match p.chars().last() {
            None => {}
            Some(c) if "pkfθʃsʧ".contains(c) => p.push('t'),
            Some('t') if !self.british && after_vowel => {
                p.pop();
                p.push_str("ɾᵻd");
            }
            Some('d' | 't') => p.push_str(if self.british { "ɪd" } else { "ᵻd" }),
            _ => p.push('d'),
        }
        p
    }

    fn gerund(&self, mut p: String) -> String {
        if !self.british && p.ends_with('t') && p.chars().rev().nth(1).is_some_and(is_vowel) {
            p.pop();
            p.push('ɾ');
        }
        p + "ɪŋ"
    }
}

fn is_vowel(c: char) -> bool {
    VOWELS.contains(c)
}

/// "stopp" -> "stop".
fn undouble(stem: &str) -> Option<String> {
    let mut c = stem.chars();
    let last = c.next_back()?;
    (c.next_back()? == last).then(|| stem[..stem.len() - last.len_utf8()].to_owned())
}

/// Plain letters and words: quotes, accents, currency, titles and numbers.
fn normalize(text: &str) -> String {
    static MONEY: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"([$£€])(\d(?:[\d,.]*\d)?)( (?:hundred|thousand|million|billion|trillion)\b)?").unwrap());
    static TITLE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\b(Mrs|Mr|Ms|Dr|St)\.").unwrap());
    static NUMBER: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\d+(?:,\d{3})*(?:\.\d+)?(?:(?:st|nd|rd|th)\b)?").unwrap());
    let t: String = text.chars().map(plain).collect();
    let t = MONEY.replace_all(&t, |c: &regex::Captures| {
        let unit = match &c[1] { "$" => "dollar", "£" => "pound", _ => "euro" };
        let scale = c.get(3).map_or("", |m| m.as_str());
        format!("{}{scale} {unit}{}", &c[2], if &c[2] == "1" && scale.is_empty() { "" } else { "s" })
    });
    let t = t.replace('%', " percent").replace('&', " and ").replace('æ', "ae").replace('œ', "oe").replace('ß', "ss");
    let t = TITLE.replace_all(&t, |c: &regex::Captures| match &c[1] {
        "Mr" => "Mister",
        "Mrs" => "Missus",
        "Ms" => "Miz",
        "Dr" => "Doctor",
        _ => "Saint",
    });
    // Spaces keep "Lv5" two words.
    let mut out = String::with_capacity(t.len());
    let mut at = 0;
    for m in NUMBER.find_iter(&t) {
        out.push_str(&t[at..m.start()]);
        if out.ends_with(char::is_alphabetic) {
            out.push(' ');
        }
        out.push_str(&number(m.as_str()));
        at = m.end();
        if t[at..].starts_with(char::is_alphabetic) {
            out.push(' ');
        }
    }
    out + &t[at..]
}

/// Straight apostrophes, and Latin letters without their marks (pinyin tones, café).
fn plain(c: char) -> char {
    match c {
        '’' | '‘' | 'ʼ' => '\'',
        'à'..='å' | 'ā' | 'ă' | 'ą' | 'ǎ' => 'a',
        'À'..='Å' | 'Ā' => 'A',
        'ç' | 'ć' | 'č' => 'c',
        'Ç' | 'Ć' | 'Č' => 'C',
        'ð' | 'ď' | 'đ' => 'd',
        'è'..='ë' | 'ē' | 'ę' | 'ě' => 'e',
        'È'..='Ë' | 'Ē' => 'E',
        'ğ' => 'g',
        'ì'..='ï' | 'ī' | 'ı' | 'ǐ' => 'i',
        'Ì'..='Ï' | 'Ī' => 'I',
        'ł' => 'l',
        'Ł' => 'L',
        'ñ' | 'ń' | 'ň' => 'n',
        'Ñ' => 'N',
        'ò'..='ö' | 'ø' | 'ō' | 'ő' | 'ǒ' => 'o',
        'Ò'..='Ö' | 'Ø' | 'Ō' => 'O',
        'ř' => 'r',
        'ś' | 'ş' | 'š' | 'ș' => 's',
        'Ś' | 'Ş' | 'Š' | 'Ș' => 'S',
        'ţ' | 'ť' | 'ț' => 't',
        'ù'..='ü' | 'ū' | 'ů' | 'ű' | 'ǔ' | 'ǖ' | 'ǘ' | 'ǚ' | 'ǜ' => 'u',
        'Ù'..='Ü' | 'Ū' => 'U',
        'ý' | 'ÿ' => 'y',
        'ź' | 'ż' | 'ž' => 'z',
        'Ź' | 'Ż' | 'Ž' => 'Z',
        _ => c,
    }
}

const ONES: [&str; 20] = [
    "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
    "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen",
];
const TENS: [&str; 10] = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"];

fn cardinal(n: u64) -> String {
    let join = |head: String, rest: u64, and: &str| if rest == 0 { head } else { format!("{head}{and}{}", cardinal(rest)) };
    match n {
        0..=19 => ONES[n as usize].into(),
        20..=99 => join(TENS[(n / 10) as usize].into(), n % 10, " "),
        100..=999 => join(format!("{} hundred", ONES[(n / 100) as usize]), n % 100, " and "),
        _ => {
            let (unit, name) = [
                (1_000_000_000_000, "trillion"),
                (1_000_000_000, "billion"),
                (1_000_000, "million"),
                (1_000, "thousand"),
            ]
            .into_iter()
            .find(|(u, _)| n >= *u)
            .unwrap();
            join(format!("{} {name}", cardinal(n / unit)), n % unit, if n % unit < 100 { " and " } else { ", " })
        }
    }
}

fn digits(s: &str) -> String {
    s.bytes().filter(u8::is_ascii_digit).map(|b| ONES[(b - b'0') as usize]).collect::<Vec<_>>().join(" ")
}

/// "1,204" / "3rd" / "1987" / "2.5" in words.
fn number(raw: &str) -> String {
    let t = raw.replace(',', "");
    let body = t.trim_end_matches(|c: char| c.is_ascii_alphabetic());
    let (whole, fraction) = body.split_once('.').unwrap_or((body, ""));
    let Some(n) = whole.parse::<u64>().ok().filter(|n| *n < 1_000_000_000_000_000) else { return digits(whole) };
    if body.len() < t.len() {
        return ordinal(&cardinal(n));
    }
    if !fraction.is_empty() {
        return format!("{} point {}", cardinal(n), digits(fraction));
    }
    // Four bare digits read as a year: 1987, 2024 (but 2005 is "two thousand and five").
    if raw.len() == 4 && (matches!(n, 1100..=1999) || matches!(n, 2010..=2099)) {
        let (a, b) = (cardinal(n / 100), n % 100);
        return match b {
            0 => format!("{a} hundred"),
            1..=9 => format!("{a} oh {}", ONES[b as usize]),
            _ => format!("{a} {}", cardinal(b)),
        };
    }
    cardinal(n)
}

fn ordinal(words: &str) -> String {
    let (head, last) = words.rsplit_once(' ').map_or(("", words), |(h, l)| (h, l));
    let last = match last {
        "one" => "first".into(),
        "two" => "second".into(),
        "three" => "third".into(),
        "five" => "fifth".into(),
        "eight" => "eighth".into(),
        "nine" => "ninth".into(),
        "twelve" => "twelfth".into(),
        w => w.strip_suffix('y').map_or_else(|| format!("{w}th"), |s| format!("{s}ieth")),
    };
    if head.is_empty() { last } else { format!("{head} {last}") }
}

/// 180,000 words. Kept as the file's text plus sorted line starts: a map of Strings would take several times the RAM.
struct Lexicon {
    text: String,
    lines: Vec<u32>,
}

impl Lexicon {
    fn new(text: String) -> Self {
        let mut lines = Vec::new();
        let mut at = 0;
        for l in text.split_inclusive('\n') {
            if l.contains(' ') {
                lines.push(at as u32);
            }
            at += l.len();
        }
        lines.sort_by(|a, b| key(&text, *a).cmp(key(&text, *b))); // stable: the first entry of a word wins
        Self { text, lines }
    }

    /// The word's phonemes; the file has them space-separated ("kokoro k ˈ O k ə ɹ O").
    fn get(&self, word: &str) -> Option<String> {
        let i = self.lines.partition_point(|l| key(&self.text, *l) < word);
        let line = self.text[*self.lines.get(i)? as usize..].lines().next()?;
        let (w, p) = line.split_once(' ')?;
        (w == word).then(|| p.split_whitespace().collect())
    }
}

fn key(text: &str, line: u32) -> &str {
    text[line as usize..].split(' ').next().unwrap_or("")
}

/// Rows of floats.
type Mat = Vec<Vec<f32>>;

/// A one-layer, one-head BART that spells out one word's phonemes, letter by letter.
struct Net {
    letters: HashMap<char, usize>,
    sounds: Vec<char>,
    weights: HashMap<String, (usize, Vec<f32>)>, // name -> (columns, row-major values)
}

impl Net {
    fn load(weights: &Path, config: &Path) -> Result<Self, String> {
        let bad = || "the pronunciation files are damaged".to_string();
        let cfg: serde_json::Value =
            serde_json::from_slice(&fs::read(config).map_err(|e| e.to_string())?).map_err(|e| e.to_string())?;
        let chars = |k: &str| cfg[k].as_str().map(|s| s.chars().collect::<Vec<_>>()).ok_or_else(bad);
        // safetensors: header length (u64 LE), JSON header, raw little-endian floats.
        let raw = fs::read(weights).map_err(|e| e.to_string())?;
        let n = u64::from_le_bytes(raw.get(..8).ok_or_else(bad)?.try_into().unwrap()) as usize;
        let split = n.checked_add(8).ok_or_else(bad)?;
        let head: serde_json::Map<String, serde_json::Value> =
            serde_json::from_slice(raw.get(8..split).ok_or_else(bad)?).map_err(|e| e.to_string())?;
        let data = &raw[split..];
        let mut map = HashMap::new();
        for (name, t) in head.iter().filter(|(k, _)| *k != "__metadata__") {
            let at = |i: usize| t["data_offsets"][i].as_u64().map(|v| v as usize).ok_or_else(bad);
            let cols = t["shape"].as_array().and_then(|s| s.last()).and_then(|v| v.as_u64()).ok_or_else(bad)? as usize;
            let bytes = data.get(at(0)?..at(1)?).ok_or_else(bad)?;
            if t["dtype"] != "F32" || cols == 0 {
                return Err(bad());
            }
            map.insert(name.clone(), (cols, bytes.as_chunks().0.iter().map(|b| f32::from_le_bytes(*b)).collect()));
        }
        let net = Self {
            letters: chars("grapheme_chars")?.into_iter().enumerate().skip(4).map(|(i, c)| (c, i)).collect(),
            sounds: chars("phoneme_chars")?,
            weights: map,
        };
        if !net.weights.contains_key("model.shared.weight") {
            return Err(bad());
        }
        Ok(net)
    }

    fn w(&self, name: &str) -> (usize, &[f32]) {
        let (c, v) = &self.weights[name];
        (*c, v)
    }

    fn linear(&self, name: &str, x: &Mat) -> Mat {
        let (cols, w) = self.w(&format!("{name}.weight"));
        let (_, b) = self.w(&format!("{name}.bias"));
        x.iter().map(|x| w.chunks_exact(cols).zip(b).map(|(row, b)| dot(row, x) + b).collect()).collect()
    }

    fn norm(&self, name: &str, x: Mat) -> Mat {
        let (_, w) = self.w(&format!("{name}.weight"));
        let (_, b) = self.w(&format!("{name}.bias"));
        x.into_iter()
            .map(|r| {
                let n = r.len() as f32;
                let mean = r.iter().sum::<f32>() / n;
                let sd = (r.iter().map(|v| (v - mean).powi(2)).sum::<f32>() / n + 1e-5).sqrt();
                r.iter().zip(w).zip(b).map(|((v, w), b)| (v - mean) / sd * w + b).collect()
            })
            .collect()
    }

    fn attend(&self, name: &str, x: &Mat, to: &Mat, causal: bool) -> Mat {
        let (q, k, v) = (
            self.linear(&format!("{name}.q_proj"), x),
            self.linear(&format!("{name}.k_proj"), to),
            self.linear(&format!("{name}.v_proj"), to),
        );
        let mixed = q
            .iter()
            .enumerate()
            .map(|(i, q)| {
                let seen = if causal { i + 1 } else { k.len() };
                let s: Vec<f32> = k[..seen].iter().map(|k| dot(q, k) / (q.len() as f32).sqrt()).collect();
                let top = s.iter().copied().fold(f32::MIN, f32::max);
                let e: Vec<f32> = s.iter().map(|s| (s - top).exp()).collect();
                let sum: f32 = e.iter().sum();
                let mut out = vec![0.0; q.len()];
                for (e, v) in e.iter().zip(&v) {
                    out.iter_mut().zip(v).for_each(|(o, v)| *o += e / sum * v);
                }
                out
            })
            .collect();
        self.linear(&format!("{name}.out_proj"), &mixed)
    }

    fn feed(&self, name: &str, x: &Mat) -> Mat {
        let mut h = self.linear(&format!("{name}.fc1"), x);
        h.iter_mut().flatten().for_each(|v| *v *= 0.5 * (1.0 + erf(*v / std::f32::consts::SQRT_2)));
        self.linear(&format!("{name}.fc2"), &h)
    }

    fn embed(&self, side: &str, ids: &[usize]) -> Mat {
        let (cols, e) = self.w("model.shared.weight");
        let (_, pos) = self.w(&format!("model.{side}.embed_positions.weight"));
        let row = |m: &'_ [f32], i: usize| m[i * cols..(i + 1) * cols].to_vec();
        let x = ids.iter().enumerate().map(|(i, id)| add(row(e, *id), &row(pos, i + 2))).collect();
        self.norm(&format!("model.{side}.layernorm_embedding"), x)
    }

    fn say(&self, word: &str) -> String {
        const MAX: usize = 60; // the model has 64 positions
        let known: Vec<usize> = word.chars().filter_map(|c| self.letters.get(&c).copied()).take(MAX).collect();
        if known.is_empty() {
            return String::new(); // another script: nothing it can spell
        }
        let ids: Vec<usize> = [1].into_iter().chain(known).chain([2]).collect();
        let sum = |a: Mat, b: &Mat| -> Mat { a.into_iter().zip(b).map(|(a, b)| add(a, b)).collect() };
        let l = "model.encoder.layers.0";
        let x = self.embed("encoder", &ids);
        let a = self.attend(&format!("{l}.self_attn"), &x, &x, false);
        let x = self.norm(&format!("{l}.self_attn_layer_norm"), sum(x, &a));
        let f = self.feed(l, &x);
        let enc = self.norm(&format!("{l}.final_layer_norm"), sum(x, &f));
        let l = "model.decoder.layers.0";
        let (cols, e) = self.w("model.shared.weight");
        let mut out = vec![1];
        // ponytail: recomputes the prefix each step; a word is ~10 steps, so a cache isn't worth the code.
        while out.len() < MAX {
            let y = self.embed("decoder", &out);
            let a = self.attend(&format!("{l}.self_attn"), &y, &y, true);
            let y = self.norm(&format!("{l}.self_attn_layer_norm"), sum(y, &a));
            let a = self.attend(&format!("{l}.encoder_attn"), &y, &enc, false);
            let y = self.norm(&format!("{l}.encoder_attn_layer_norm"), sum(y, &a));
            let f = self.feed(l, &y);
            let y = self.norm(&format!("{l}.final_layer_norm"), sum(y, &f));
            let last = &y[y.len() - 1];
            let best = e.chunks_exact(cols).map(|r| dot(r, last)).enumerate().max_by(|a, b| a.1.total_cmp(&b.1));
            match best {
                Some((t, _)) if t != 2 => out.push(t),
                _ => break,
            }
        }
        out.iter().filter(|t| **t > 3).filter_map(|t| self.sounds.get(*t)).collect()
    }
}

fn dot(a: &[f32], b: &[f32]) -> f32 {
    a.iter().zip(b).map(|(a, b)| a * b).sum()
}

fn add(mut a: Vec<f32>, b: &[f32]) -> Vec<f32> {
    a.iter_mut().zip(b).for_each(|(a, b)| *a += b);
    a
}

/// Abramowitz & Stegun 7.1.26, within 1.5e-7.
fn erf(x: f32) -> f32 {
    let t = 1.0 / (1.0 + 0.327_591_1 * x.abs());
    let p = t * (0.254_829_6 + t * (-0.284_496_74 + t * (1.421_413_7 + t * (-1.453_152 + t * 1.061_405_4))));
    (1.0 - p * (-x * x).exp()).copysign(x)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn numbers_and_symbols_become_words() {
        for (raw, want) in [
            ("He paid $5.", "He paid five dollars."),
            ("$2.5 million", "two point five million dollars"),
            ("£1", "one pound"),
            ("In 1987, 1,204 men", "In nineteen eighty seven, one thousand, two hundred and four men"),
            ("1905", "nineteen oh five"),
            ("the 21st and 40th", "the twenty first and fortieth"),
            ("Lv5x 99%", "Lv five x ninety nine percent"),
            ("007", "seven"),
            ("99999999999999999999", &["nine"; 20].join(" ")),
            ("Mr. Xiǎo’s café", "Mister Xiao's cafe"),
        ] {
            assert_eq!(normalize(raw), want, "{raw}");
        }
    }

    #[test]
    fn lexicon_finds_words() {
        let l = Lexicon::new("zoo z ˈ u\nant ˈ æ n t\nant x\n".into());
        assert_eq!(l.get("ant").unwrap(), "ˈænt");
        assert_eq!(l.get("zoo").unwrap(), "zˈu");
        assert!(l.get("bee").is_none() && l.get("zz").is_none());
    }

    /// Prints phonemes for lines from a file, with a real model folder:
    /// `G2P_DIR=… G2P_LINES=lines.txt cargo test -p bt-core g2p_live -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn g2p_live() {
        let dir = std::env::var("G2P_DIR").unwrap();
        let text = fs::read_to_string(std::env::var("G2P_LINES").unwrap()).unwrap();
        for gb in [false, true] {
            let g = G2p::load(Path::new(&dir), gb).unwrap();
            text.lines().for_each(|l| println!("P|{}", g.phonemes(l)));
            assert_eq!(g.phonemes("他说。"), "");
        }
    }
}
