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
    offset_minutes: jint,
) {
    if let Ok(i) = usize::try_from(index) {
        crate::api::tts::on_playing(i, offset_minutes);
    }
}

/// Everything queued has been played: see `api::tts::on_finished`.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustTts_finished<'caller>(
    _env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    offset_minutes: jint,
) {
    crate::api::tts::on_finished(offset_minutes);
}

/// Seconds the voice was heard since the last report: see `api::stats::listened`.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustTts_listened<'caller>(
    _env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    book_id: jlong,
    seconds: jint,
    offset_minutes: jint,
) {
    crate::api::stats::listened(book_id, seconds.max(0) as u32, offset_minutes);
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

/// How LocalVoice.kt says one sentence with a downloaded model: see `api::tts::local_plan`.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustTts_localPlan<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    voice: JString<'caller>,
    text: JString<'caller>,
    lang: JString<'caller>,
) -> JString<'caller> {
    env.with_env(|env| {
        let out = crate::api::tts::local_plan(&voice.try_to_string(env)?, &text.try_to_string(env)?, &lang.try_to_string(env)?);
        JString::from_str(env, out)
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

/// Keep the calling thread, and every thread it starts, on the fast CPU cores; returns how many there are, 0 when
/// the cores are all alike or can't be told apart. Speech is made in step, so one slow core holds the others back:
/// on a Unisoc T612 two fast cores beat all eight (0.97 against 1.26 s per second of speech).
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_RustTts_fastCores<'caller>(
    _env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
) -> jint {
    let speed: Vec<u32> = (0..libc::CPU_SETSIZE as usize)
        .map_while(|i| std::fs::read_to_string(format!("/sys/devices/system/cpu/cpu{i}/cpu_capacity")).ok()?.trim().parse().ok())
        .collect();
    let top = speed.iter().copied().max().unwrap_or(0);
    let fast: Vec<usize> = (0..speed.len()).filter(|i| speed[*i] * 10 >= top * 6).collect();
    if fast.len() == speed.len() {
        return 0;
    }
    // SAFETY: cpu_set_t is plain bits, the indexes are below CPU_SETSIZE, and 0 means the calling thread.
    let ok = unsafe {
        let mut set: libc::cpu_set_t = std::mem::zeroed();
        fast.iter().for_each(|i| libc::CPU_SET(*i, &mut set));
        libc::sched_setaffinity(0, size_of::<libc::cpu_set_t>(), &set) == 0
    };
    if ok { fast.len() as jint } else { 0 }
}
