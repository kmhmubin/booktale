//! JNI surface for the Kotlin update worker (`app.booktale.RustUpdates`): runs without the Flutter engine.

use jni::EnvUnowned;
use jni::objects::{JClass, JString};

/// Open the library at `data_dir` if needed, check every library novel, and return the summary as JSON
/// (`{"novels":[{"title","count","first","last"}],"failed":n}`), or `{"error":"…"}`.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustUpdates_check<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    data_dir: JString<'caller>,
) -> JString<'caller> {
    env.with_env(|env| {
        let dir = data_dir.try_to_string(env)?;
        let out = crate::api::library::ensure_open(dir)
            .and_then(|_| crate::api::updates::check_all())
            .map(|s| serde_json::to_string(&s).unwrap_or_default())
            .unwrap_or_else(|e| serde_json::json!({ "error": e }).to_string());
        JString::from_str(env, out)
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

/// A notification button (`read`, `download`, `off`); returns chapters queued, or -1 on error.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustUpdates_act<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    data_dir: JString<'caller>,
    action: JString<'caller>,
    arg: JString<'caller>,
) -> jni::sys::jint {
    env.with_env(|env| -> jni::errors::Result<jni::sys::jint> {
        let dir = data_dir.try_to_string(env)?;
        let action = action.try_to_string(env)?;
        let arg = arg.try_to_string(env)?;
        Ok(crate::api::library::ensure_open(dir)
            .and_then(|_| crate::api::updates::notification_action(&action, &arg))
            .map_or(-1, |n| n as jni::sys::jint))
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

/// The automatic backup, on its own daily worker so it runs with update checks off: 1 made, 0 not due, -1 failed.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustUpdates_backup<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    data_dir: JString<'caller>,
) -> jni::sys::jint {
    env.with_env(|env| -> jni::errors::Result<jni::sys::jint> {
        let dir = data_dir.try_to_string(env)?;
        Ok(crate::api::library::ensure_open(dir)
            .and_then(|_| crate::api::library::with(|s| s.backup_if_due()))
            .map_or(-1, |made| made as jni::sys::jint))
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

/// Reading reminder text as `"title\ntext"`, or `""` when today's goal is met already (no reminder).
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustUpdates_reminder<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    data_dir: JString<'caller>,
    offset_minutes: jni::sys::jint,
) -> JString<'caller> {
    env.with_env(|env| {
        let dir = data_dir.try_to_string(env)?;
        let today = bt_core::stats::local(bt_core::storage::now(), offset_minutes).0;
        let out = crate::api::library::ensure_open(dir)
            .and_then(|_| crate::api::library::with(|s| s.reminder(today)))
            .map(|r| r.map(|(t, x)| format!("{t}\n{x}")).unwrap_or_default())
            .unwrap_or_else(|_| "Time to read\nYour library is open where you left off.".into());
        JString::from_str(env, out)
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

/// Write what the home-screen widgets show (`widget_state.json` in the library folder); false on error.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustUpdates_widgets<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    data_dir: JString<'caller>,
    offset_minutes: jni::sys::jint,
) -> jni::sys::jboolean {
    env.with_env(|env| -> jni::errors::Result<jni::sys::jboolean> {
        let dir = data_dir.try_to_string(env)?;
        let today = bt_core::stats::local(bt_core::storage::now(), offset_minutes).0;
        Ok(crate::api::library::ensure_open(dir)
            .and_then(|_| crate::api::library::with(|s| s.write_widget_state(today)))
            .is_ok()
            .into())
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}
