pub mod api;
mod block;
mod frb_generated;
#[cfg(target_os = "android")]
mod jni_downloads;
#[cfg(target_os = "android")]
pub(crate) mod jni_folder;
#[cfg(target_os = "android")]
mod jni_tts;
#[cfg(target_os = "android")]
mod jni_sync;
#[cfg(target_os = "android")]
mod jni_updates;

use std::sync::{LazyLock, Mutex, MutexGuard};

/// One read-aloud queue per process, shared by Flutter (FRB) and the Kotlin service (JNI),
/// so playback keeps going after the Flutter UI is gone.
static TTS: LazyLock<Mutex<bt_core::tts::Queue>> = LazyLock::new(Default::default);

pub(crate) fn tts() -> MutexGuard<'static, bt_core::tts::Queue> {
    TTS.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}
