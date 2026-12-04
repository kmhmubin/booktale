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
        _ => {
            eprintln!("usage: booktale-cli hello");
            ExitCode::from(2)
        }
    }
}
