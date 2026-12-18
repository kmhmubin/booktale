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
