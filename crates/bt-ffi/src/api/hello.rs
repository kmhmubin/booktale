use std::time::Duration;

/// Greeting from the Rust core (sync: cheap, no I/O).
#[flutter_rust_bridge::frb(sync)]
pub fn greet(name: String) -> String {
    bt_core::hello(&name)
}

/// Runs a line of JS in the plugin sandbox (async: off the UI thread).
pub fn js_hello() -> Result<String, String> {
    bt_sources::eval_js("'Hello from the JS sandbox: 6 x 7 = ' + 6 * 7", Duration::from_secs(15))
}

#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    // Not setup_default_user_utils: it logs everything, and the HTML parser has a line for every character run it reads.
    // On a phone that made reading a chapter many times slower, and put its words in the system log.
    flutter_rust_bridge::setup_log_to_console(log::LevelFilter::Warn);
    flutter_rust_bridge::setup_backtrace();
}
