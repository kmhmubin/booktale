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
        Some(cmd @ ("import" | "books" | "chapters" | "read")) => match library(cmd, std::env::args().nth(2)) {
            Ok(()) => ExitCode::SUCCESS,
            Err(e) => {
                eprintln!("error: {e}");
                ExitCode::FAILURE
            }
        },
        _ => {
            eprintln!(
                "usage: booktale-cli hello | fetch <url> | import <book.epub|book.txt> | books | chapters <book_id> | read <chapter_id>\n\
                 library commands use $BOOKTALE_DATA (default ./booktale-data)"
            );
            ExitCode::from(2)
        }
    }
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
                }
            }
        }
    }
    Ok(())
}
