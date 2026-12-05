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
        _ => {
            eprintln!("usage: booktale-cli hello | fetch <url>");
            ExitCode::from(2)
        }
    }
}
