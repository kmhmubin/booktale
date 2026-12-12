//! JNI surface for the Kotlin download worker (`app.booktale.RustDownloads`): runs without the Flutter engine.

use std::time::Duration;

use jni::EnvUnowned;
use jni::objects::{JClass, JString};

/// Open the library at `data_dir` if needed and fetch queued chapters for up to `seconds`. Returns the run summary
/// as JSON (`{"done","finished":[titles],"waiting","failed","notify"}`), or `{"error":"…"}`.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustDownloads_run<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    data_dir: JString<'caller>,
    seconds: jni::sys::jint,
) -> JString<'caller> {
    env.with_env(|env| {
        let dir = data_dir.try_to_string(env)?;
        let out = crate::api::library::ensure_open(dir)
            .and_then(|_| crate::api::downloads::run(Duration::from_secs(seconds.max(1) as u64)))
            .map(|s| serde_json::to_string(&s).unwrap_or_default())
            .unwrap_or_else(|e| serde_json::json!({ "error": e }).to_string());
        JString::from_str(env, out)
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}
