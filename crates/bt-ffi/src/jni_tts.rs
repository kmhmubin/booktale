//! JNI surface for the Kotlin TTS service (`app.booktale.RustTts`). Kept tiny on purpose.

use jni::objects::{JClass, JString};
use jni::sys::jint;
use jni::EnvUnowned;

/// Next segment as `"<lang>:<text>"` (lang may be empty, e.g. `":Hello."`), or "" when finished.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustTts_nextSegment<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
) -> JString<'caller> {
    let next = crate::tts()
        .next_segment()
        .map(|(_, s)| format!("{}:{}", s.lang, s.text))
        .unwrap_or_default();
    env.with_env(|env| JString::from_str(env, next))
        .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

/// The player reports which segment is audible now.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustTts_setPlaying<'caller>(
    _env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    index: jint,
) {
    if let Ok(i) = usize::try_from(index) {
        crate::tts().set_playing(i);
    }
}
