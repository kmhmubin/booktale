//! Turns on `site_tests` when a plugins checkout with its own tests sits at `plugins/` (optional, not in git).
fn main() {
    let tests = concat!(env!("CARGO_MANIFEST_DIR"), "/../../plugins/tests/sites.rs");
    println!("cargo::rerun-if-changed={tests}");
    println!("cargo::rustc-check-cfg=cfg(site_tests)");
    if std::path::Path::new(tests).is_file() {
        println!("cargo::rustc-cfg=site_tests");
    }
}
