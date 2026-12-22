//! JNI surface for the Kotlin background sync job (`app.booktale.RustSync`, Sync Settings): no Flutter engine.

use jni::EnvUnowned;
use jni::objects::{JClass, JString};

/// `{"on","provider","dropbox_token","dropbox_key"}`, or `{"error":…}`.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustSync_state<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    data_dir: JString<'caller>,
) -> JString<'caller> {
    env.with_env(|env| {
        let dir = data_dir.try_to_string(env)?;
        let out = crate::api::library::ensure_open(dir)
            .and_then(|_| crate::api::sync::background_state())
            .unwrap_or_else(|e| serde_json::json!({ "error": e }))
            .to_string();
        JString::from_str(env, out)
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

/// One sync round; "" when it worked, else why (kept for the Couldn't sync banner too).
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustSync_run<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    data_dir: JString<'caller>,
    provider: JString<'caller>,
    token: JString<'caller>,
    app_key: JString<'caller>,
    device: JString<'caller>,
) -> JString<'caller> {
    env.with_env(|env| {
        let dir = data_dir.try_to_string(env)?;
        let auth = crate::api::sync::CloudAuth {
            provider: provider.try_to_string(env)?,
            token: token.try_to_string(env)?,
            app_key: app_key.try_to_string(env)?,
        };
        let device = device.try_to_string(env)?;
        let out = crate::api::library::ensure_open(dir)
            .and_then(|_| crate::api::sync::sync_now(auth, device))
            .map_or_else(|e| e, |_| String::new());
        JString::from_str(env, out)
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}
