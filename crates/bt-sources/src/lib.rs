//! Sandboxed JS runtime for source plugins.
//! No filesystem, OS, or network access: plain QuickJS intrinsics only.

use std::time::{Duration, Instant};

use rquickjs::{CatchResultExt, Coerced, Context, Runtime};

/// Per-runtime memory cap (spec §9.1). Was 32 MB: NovelCool's Martial Lord page (4.5 MB, 5,461 chapters) ran out
/// and failed as "Couldn't Read" (24 Dec 2026); it needs 48. 64 leaves room for a novel twice that size. Each
/// call gets a fresh runtime, so the memory is held only while a page is parsed.
pub const MEMORY_LIMIT_BYTES: usize = 64 * 1024 * 1024;

/// Evaluate `code` in a fresh sandbox and return the result as a string.
/// Aborts when `timeout` passes or the memory cap is hit.
// ponytail: String errors for the hello probe; typed SourceError arrives with the plugin host in Phase 2.
pub fn eval_js(code: &str, timeout: Duration) -> Result<String, String> {
    let rt = Runtime::new().map_err(|e| e.to_string())?;
    rt.set_memory_limit(MEMORY_LIMIT_BYTES);
    let deadline = Instant::now() + timeout;
    rt.set_interrupt_handler(Some(Box::new(move || Instant::now() > deadline)));

    let ctx = Context::full(&rt).map_err(|e| e.to_string())?;
    ctx.with(|ctx| {
        ctx.eval::<Coerced<String>, _>(code)
            .catch(&ctx)
            .map(|v| v.0)
            .map_err(|e| e.to_string())
    })
}

mod source;

pub use source::{
    ChapterLink, ChapterPage, Filter, FilterOption, NovelDetails, NovelItem, NovelPage, Source, SourceError,
};

#[cfg(test)]
mod tests {
    use super::*;

    const T: Duration = Duration::from_secs(5);

    #[test]
    fn evaluates_expression() {
        assert_eq!(eval_js("'6 x 7 = ' + 6 * 7", T).unwrap(), "6 x 7 = 42");
    }

    #[test]
    fn reports_js_errors() {
        assert!(eval_js("throw new Error('boom')", T).unwrap_err().contains("boom"));
    }

    #[test]
    fn has_no_os_access() {
        let probe = "[typeof require, typeof std, typeof os, typeof fetch].join()";
        assert_eq!(eval_js(probe, T).unwrap(), "undefined,undefined,undefined,undefined");
    }

    #[test]
    fn stops_infinite_loop_at_deadline() {
        let start = Instant::now();
        assert!(eval_js("while (true) {}", Duration::from_millis(100)).is_err());
        assert!(start.elapsed() < Duration::from_secs(2));
    }

    #[test]
    fn enforces_memory_limit() {
        assert!(eval_js("new Array(1e8).fill(1.5).length", T).is_err());
    }
}
