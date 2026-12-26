use std::process::ExitCode;
use std::time::Duration;

fn main() -> ExitCode {
    match std::env::args().nth(1).as_deref() {
        Some("hello") => {
            println!("{}", bt_core::hello("CLI"));
            match bt_sources::eval_js("'Hello from the JS sandbox: 6 x 7 = ' + 6 * 7", Duration::from_secs(15)) {
                Ok(s) => println!("{s}"),
                Err(e) => {
                    eprintln!("js error: {e}");
                    return ExitCode::FAILURE;
                }
            }
            ExitCode::SUCCESS
        }
        Some("fetch") => {
            let Some(url) = std::env::args().nth(2) else {
                eprintln!("usage: booktale-cli fetch <url>");
                return ExitCode::from(2);
            };
            match bt_core::net::get(&url, None, bt_core::net::DEFAULT_USER_AGENT) {
                Ok(page) => {
                    let title = page.body.split("<title>").nth(1).and_then(|t| t.split('<').next()).unwrap_or("");
                    println!("OK {} {} bytes, title: {}", page.status, page.body.len(), title.trim());
                    ExitCode::SUCCESS
                }
                Err(e @ bt_core::net::FetchError::ChallengeRequired { .. }) => {
                    println!("CHALLENGE {e}");
                    ExitCode::from(3)
                }
                Err(e) => {
                    println!("ERROR {e}");
                    ExitCode::FAILURE
                }
            }
        }
        Some("test-sources") => {
            let files: Vec<String> = std::env::args().skip(2).collect();
            if files.is_empty() {
                eprintln!("usage: booktale-cli test-sources <plugin.js>...");
                return ExitCode::from(2);
            }
            let mut ok = true;
            for f in &files {
                match test_source(f) {
                    Ok(()) => println!("PASS {f}\n"),
                    Err(e) => {
                        println!("FAIL {f}: {e}\n");
                        ok = false;
                    }
                }
            }
            if ok { ExitCode::SUCCESS } else { ExitCode::FAILURE }
        }
        Some("plugins-index") => {
            let (Some(dir), Some(key)) = (std::env::args().nth(2), std::env::args().nth(3)) else {
                eprintln!("usage: booktale-cli plugins-index <plugins dir> <signing key file>");
                return ExitCode::from(2);
            };
            match plugins_index(&dir, &key) {
                Ok(n) => {
                    println!("{n}");
                    ExitCode::SUCCESS
                }
                Err(e) => {
                    eprintln!("error: {e}");
                    ExitCode::FAILURE
                }
            }
        }
        Some("source-novel") => {
            let (Some(plugin), Some(url)) = (std::env::args().nth(2), std::env::args().nth(3)) else {
                eprintln!("usage: booktale-cli source-novel <plugin.js> <novel url>");
                return ExitCode::from(2);
            };
            let t = std::time::Instant::now();
            let novel = || -> Result<(), Box<dyn std::error::Error>> {
                let d = bt_sources::Source::load(&std::fs::read_to_string(plugin)?)?.novel(&url)?;
                println!("{} · {} chapters · {:?} · {:.1}s", d.title, d.chapters.len(), d.status, t.elapsed().as_secs_f32());
                Ok(())
            };
            match novel() {
                Ok(()) => ExitCode::SUCCESS,
                Err(e) => {
                    eprintln!("error after {:.1}s: {e}", t.elapsed().as_secs_f32());
                    ExitCode::FAILURE
                }
            }
        }
        Some("source-read") => {
            let (Some(plugin), Some(url)) = (std::env::args().nth(2), std::env::args().nth(3)) else {
                eprintln!("usage: booktale-cli source-read <plugin.js> <chapter url>");
                return ExitCode::from(2);
            };
            let read = || -> Result<(), Box<dyn std::error::Error>> {
                for (heading, p) in bt_sources::Source::load(&std::fs::read_to_string(plugin)?)?.chapter(&url)? {
                    println!("{}{p}\n", if heading { "## " } else { "" });
                }
                Ok(())
            };
            match read() {
                Ok(()) => ExitCode::SUCCESS,
                Err(e) => {
                    eprintln!("error: {e}");
                    ExitCode::FAILURE
                }
            }
        }
        Some(cmd @ ("import" | "books" | "chapters" | "read")) => match library(cmd, std::env::args().nth(2)) {
            Ok(()) => ExitCode::SUCCESS,
            Err(e) => {
                eprintln!("error: {e}");
                ExitCode::FAILURE
            }
        },
        _ => {
            eprintln!(
                "usage: booktale-cli hello | fetch <url> | test-sources <plugin.js>... | plugins-index <dir> <key> | source-novel <plugin.js> <url> | source-read <plugin.js> <url> | import <book.epub|book.txt> | books | chapters <book_id> | read <chapter_id>\n\
                 library commands use $BOOKTALE_DATA (default ./booktale-data)"
            );
            ExitCode::from(2)
        }
    }
}

/// Write `<dir>/index.json` for every `<dir>/*.js` plugin and sign it into `index.json.sig` (spec §9.1). The key
/// file holds a hex 32-byte Ed25519 seed; a missing one is created from /dev/urandom. Keep it out of the repo.
fn plugins_index(dir: &str, key_file: &str) -> Result<String, Box<dyn std::error::Error>> {
    use bt_core::extensions::{Entry, Index, public_key, sha256_hex, sign, unhex};
    use std::io::Read;
    if !std::path::Path::new(key_file).exists() {
        let mut seed = [0u8; 32];
        std::fs::File::open("/dev/urandom")?.read_exact(&mut seed)?;
        std::fs::write(key_file, seed.iter().map(|b| format!("{b:02x}")).collect::<String>())?;
    }
    let seed: [u8; 32] = unhex(std::fs::read_to_string(key_file)?.trim())
        .and_then(|v| v.try_into().ok())
        .ok_or("key file must hold 64 hex characters")?;
    let mut files: Vec<_> = std::fs::read_dir(dir)?
        .filter_map(|e| e.ok().map(|e| e.path()))
        .filter(|p| p.extension().is_some_and(|x| x == "js"))
        .collect();
    files.sort();
    let mut plugins = Vec::new();
    for f in files {
        let code = std::fs::read_to_string(&f)?;
        let s = bt_sources::Source::load(&code)?;
        // The site's logo, when `icons/<id>.png` sits beside the plugins.
        let icon = format!("icons/{}.png", s.id);
        let icon = std::path::Path::new(dir).join(&icon).exists().then_some(icon);
        plugins.push(Entry {
            url: f.file_name().unwrap().to_string_lossy().into_owned(),
            sha256: sha256_hex(code.as_bytes()),
            id: s.id,
            name: s.name,
            lang: s.lang,
            version: s.version,
            base_url: s.base_url,
            allowed_domains: s.allowed_domains,
            nsfw: s.nsfw,
            api: s.api,
            icon,
            changes: None,
        });
    }
    let n = plugins.len();
    let body = serde_json::to_vec_pretty(&Index { name: "Booktale".into(), plugins })?;
    std::fs::write(format!("{dir}/index.json"), &body)?;
    std::fs::write(format!("{dir}/index.json.sig"), sign(&seed, &body))?;
    Ok(format!("{n} plugins signed; public key {}", public_key(&seed)))
}

/// Library commands against the data directory in `$BOOKTALE_DATA`.
fn library(cmd: &str, arg: Option<String>) -> Result<(), Box<dyn std::error::Error>> {
    let mut store = bt_core::storage::Store::open(std::env::var("BOOKTALE_DATA").unwrap_or_else(|_| "booktale-data".into()))?;
    if let Some(p) = &store.quarantined {
        eprintln!("note: database was damaged, moved aside to {}", p.display());
    }
    let id = || arg.as_deref().and_then(|a| a.parse::<i64>().ok()).ok_or("expected a number");
    match cmd {
        "import" => {
            let path = arg.as_deref().ok_or("expected a file")?;
            let t = std::time::Instant::now();
            let book_id = store.import_path(std::path::Path::new(path))?;
            let chapters = store.chapters(book_id)?;
            println!("book {book_id}: {} chapters in {:?}", chapters.len(), t.elapsed());
        }
        "books" => {
            for b in store.books(bt_core::library::Visibility::ExcludeHidden, None)? {
                println!("{:>4}  {}  ({} chapters)", b.id, b.title, b.total_chapters);
            }
        }
        "chapters" => {
            for c in store.chapters(id()?)? {
                println!("{:>6}  #{:<5} {}  ({} words)", c.id, c.chapter_index + 1, c.title, c.word_count);
            }
        }
        _ => {
            for b in store.chapter_blocks(id()?)? {
                match b {
                    bt_core::model::ReaderBlock::Heading { text } => println!("## {text}\n"),
                    bt_core::model::ReaderBlock::Paragraph { text, .. } => println!("{text}\n"),
                    bt_core::model::ReaderBlock::Image { path } => println!("[image: {path}]\n"),
                }
            }
        }
    }
    Ok(())
}

/// Live check of one plugin (spec §9.1): popular, search, novel page, first chapter, each must return something.
fn test_source(path: &str) -> Result<(), Box<dyn std::error::Error>> {
    let t = std::time::Instant::now();
    let src = bt_sources::Source::load(&std::fs::read_to_string(path)?)?;
    println!("{} ({})", src.name, src.base_url);

    let popular = src.popular(1)?;
    let first = popular.novels.first().ok_or("popular: no novels")?;
    println!("  popular   {} novels, next page: {}, first: {}", popular.novels.len(), popular.has_next, first.title);
    if first.cover.is_none() {
        println!("  warning   first novel has no cover");
    }

    if popular.has_next {
        let two = src.popular(2)?;
        let fresh = two.novels.iter().filter(|n| popular.novels.iter().all(|o| o.url != n.url)).count();
        println!("  page 2    {} novels, {fresh} new", two.novels.len());
        if fresh == 0 {
            return Err("popular: page 2 repeats page 1".into());
        }
    }

    let word = first.title.split_whitespace().max_by_key(|w| w.len()).unwrap_or("the");
    let found = src.search(word, 1)?;
    println!("  search    \"{word}\": {} novels", found.novels.len());
    if found.novels.is_empty() {
        return Err(format!("search for \"{word}\" found nothing").into());
    }

    let novel = src.novel(&first.url)?;
    println!(
        "  novel     {} by {} · {} · {} genres · {} chapters · cover {} · summary {} chars",
        novel.title,
        novel.author.as_deref().unwrap_or("?"),
        novel.status.as_deref().unwrap_or("?"),
        novel.genres.len(),
        novel.chapters.len(),
        if novel.cover.is_some() { "yes" } else { "NO" },
        novel.summary.as_deref().map_or(0, |s| s.chars().count())
    );
    println!("  url       {}", first.url);
    if src.by_author
        && let Some(author) = novel.author.as_deref().and_then(|a| a.split(',').next())
    {
        let by = src.by_author(author, 1)?;
        println!("  author    {author}: {} novels", by.novels.len());
        if by.novels.is_empty() {
            return Err("more by author found nothing".into());
        }
    }
    if novel.more_chapters {
        let more = src.chapter_page(&first.url, 2)?;
        println!("  page 2    {} chapters, more: {}", more.chapters.len(), more.has_next);
    }
    let ch = novel.chapters.first().ok_or("novel: no chapters")?;

    // A site that keeps chapters for its members (Fiction Zone) can't be read signed out: list and novel passed.
    let paras = match src.chapter(&ch.url) {
        Err(bt_sources::SourceError::SignInRequired(why)) => {
            println!("  chapter   {}: needs sign-in ({why})", ch.title);
            println!("  time      {:.1?}", t.elapsed());
            return Ok(());
        }
        r => r?,
    };
    let words: usize = paras.iter().map(|(_, p)| p.split_whitespace().count()).sum();
    println!("  chapter   {}: {} paragraphs, {words} words", ch.title, paras.len());
    if words < 100 {
        return Err("chapter text under 100 words".into());
    }
    println!("  time      {:.1?}", t.elapsed());
    Ok(())
}
