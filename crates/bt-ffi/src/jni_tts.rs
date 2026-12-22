//! JNI surface for the Kotlin TTS service (`app.booktale.RustTts`). Kept tiny on purpose.

use jni::objects::{JClass, JString};
use jni::sys::{jboolean, jint, jlong};
use jni::EnvUnowned;

/// Next segment: see `api::tts::next_for_player`.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustTts_nextSegment<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
) -> JString<'caller> {
    let next = crate::api::tts::next_for_player();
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
        crate::api::tts::on_playing(i);
    }
}

/// Title of a chapter of the book being read aloud, for the lock screen.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustTts_chapterTitle<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    chapter_id: jlong,
) -> JString<'caller> {
    let title = crate::api::tts::chapter_title(chapter_id);
    env.with_env(|env| JString::from_str(env, title))
        .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

/// Lock-screen ⏮ / ⏭ move by chapter: see `api::tts::skip_chapter`. Blocks while an online chapter loads.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustTts_skipChapter<'caller>(
    _env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    dir: jint,
) -> jboolean {
    crate::api::tts::skip_chapter(dir).into()
}

/// One segment in a cloud voice: audio file path, or "!<reason>" (see `api::tts::synth`). Blocks on the network.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustTts_synth<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    voice: JString<'caller>,
    key: JString<'caller>,
    text: JString<'caller>,
) -> JString<'caller> {
    env.with_env(|env| {
        let out = crate::api::tts::synth(&voice.try_to_string(env)?, &key.try_to_string(env)?, &text.try_to_string(env)?);
        JString::from_str(env, out)
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

/// An app setting (the service reads the sealed cloud voice keys).
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustTts_pref<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    key: JString<'caller>,
) -> JString<'caller> {
    env.with_env(|env| {
        let v = crate::api::library::app_pref(key.try_to_string(env)?).unwrap_or_default();
        JString::from_str(env, v)
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

/// Folder of the downloaded Kokoro model, or "" (TtsService loads it with sherpa-onnx).
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustTts_kokoroDir<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
) -> JString<'caller> {
    env.with_env(|env| JString::from_str(env, crate::api::tts::kokoro_dir()))
        .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}
