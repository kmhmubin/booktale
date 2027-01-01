//! The Booktale folder on Android: Rust opens files in the folder the person picked through `app.booktale.Folder`
//! (Storage Access Framework, which gives no file paths). Kotlin hands back an open file descriptor that Rust owns
//! from then on, so reads and writes are ordinary file I/O.

use std::fs::File;
use std::io;
use std::os::fd::FromRawFd;
use std::sync::{Arc, OnceLock};

use bt_core::folder::{Entry, Folder, Mode};
use jni::objects::{JClass, JString};
use jni::refs::Global;
use jni::{Env, EnvUnowned, JValue, JavaVM, jni_sig, jni_str};

/// The VM and `app.booktale.Folder`, kept from `attach` (a Rust worker thread can't look up app classes itself).
static BRIDGE: OnceLock<(JavaVM, Global<JClass<'static>>)> = OnceLock::new();

/// Called by `Folder` when the app process starts, before Flutter or a worker opens the library.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_booktale_Folder_attach<'caller>(mut env: EnvUnowned<'caller>, class: JClass<'caller>) {
    env.with_env(|env| -> jni::errors::Result<()> {
        if BRIDGE.get().is_none() {
            let vm = env.get_java_vm()?;
            let class = env.new_global_ref(&class)?;
            let _ = BRIDGE.set((vm, class));
        }
        Ok(())
    })
    .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

fn call<T>(f: impl FnOnce(&mut Env, &Global<JClass<'static>>) -> jni::errors::Result<T>) -> io::Result<T> {
    let (vm, class) = BRIDGE.get().ok_or_else(|| io::Error::other("Booktale folder isn't attached"))?;
    vm.attach_current_thread(|env| f(env, class)).map_err(|e: jni::errors::Error| io::Error::other(e.to_string()))
}

/// The Booktale folder (`slot` 0), one being moved to (`slot` 1), or the folder that was picked, around it (`slot` 2).
pub struct Picked {
    pub slot: i32,
}

impl Folder for Picked {
    fn open(&self, rel: &str, mode: Mode) -> io::Result<File> {
        let mode = match mode {
            Mode::Read => 0,
            Mode::Write => 1,
            Mode::Append => 2,
        };
        let fd = call(|env, class| {
            let rel = JString::from_str(env, rel)?;
            env.call_static_method(
                class,
                jni_str!("open"),
                jni_sig!("(ILjava/lang/String;I)I"),
                &[JValue::Int(self.slot), JValue::from(&rel), JValue::Int(mode)],
            )?
            .i()
        })?;
        match fd {
            -1 => Err(io::Error::new(io::ErrorKind::NotFound, rel.to_string())),
            fd if fd < 0 => Err(io::Error::other(format!("Couldn't open {rel} in the Booktale folder"))),
            // SAFETY: Kotlin detached this descriptor from its ParcelFileDescriptor; nothing else owns or closes it.
            fd => Ok(unsafe { File::from_raw_fd(fd) }),
        }
    }

    fn remove(&self, rel: &str) -> io::Result<()> {
        let ok = call(|env, class| {
            let rel = JString::from_str(env, rel)?;
            env.call_static_method(
                class,
                jni_str!("remove"),
                jni_sig!("(ILjava/lang/String;)Z"),
                &[JValue::Int(self.slot), JValue::from(&rel)],
            )?
            .z()
        })?;
        if ok { Ok(()) } else { Err(io::Error::other(format!("Couldn't delete {rel} in the Booktale folder"))) }
    }

    /// Kotlin answers one entry per line: `name\tsize\td|f`, or `!` for a folder that can't be read.
    fn list(&self, rel: &str) -> io::Result<Vec<Entry>> {
        let text = call(|env, class| {
            let rel = JString::from_str(env, rel)?;
            let out = env
                .call_static_method(
                    class,
                    jni_str!("list"),
                    jni_sig!("(ILjava/lang/String;)Ljava/lang/String;"),
                    &[JValue::Int(self.slot), JValue::from(&rel)],
                )?
                .l()?;
            env.cast_local::<JString>(out)?.try_to_string(env)
        })?;
        if text == "!" {
            return Err(io::Error::other(format!("Couldn't read {rel} in the folder")));
        }
        Ok(text
            .lines()
            .filter_map(|l| {
                let mut p = l.split('\t');
                let (name, size, kind) = (p.next()?, p.next()?, p.next()?);
                Some(Entry { name: name.to_string(), size: size.parse().unwrap_or(0), dir: kind == "d" })
            })
            .collect())
    }
}

/// Whether a folder is picked in `slot`.
fn has(slot: i32) -> bool {
    call(|env, class| {
        env.call_static_method(class, jni_str!("has"), jni_sig!("(I)Z"), &[JValue::Int(slot)])?.z()
    })
    .unwrap_or(false)
}

/// The picked folder, if there is one.
pub fn picked() -> Option<Arc<dyn Folder>> {
    has(0).then(|| Arc::new(Picked { slot: 0 }) as Arc<dyn Folder>)
}

/// The folder the person picked, with their own books; the Booktale folder is inside it, or is it.
pub fn source() -> Option<Arc<dyn Folder>> {
    has(2).then(|| Arc::new(Picked { slot: 2 }) as Arc<dyn Folder>)
}

/// The folder just picked as the new location, if there is one.
pub fn pending() -> Option<Arc<dyn Folder>> {
    has(1).then(|| Arc::new(Picked { slot: 1 }) as Arc<dyn Folder>)
}

/// How a move ends, for Kotlin's `commit`.
pub enum Outcome {
    /// The move failed: forget the new pick, keep the current folder.
    Cancel = 0,
    /// The new pick becomes the folder.
    Switch = 1,
    /// Everything went back inside the app: forget the folder.
    Forget = 2,
}

pub fn commit(outcome: Outcome) -> io::Result<()> {
    call(|env, class| {
        env.call_static_method(class, jni_str!("commit"), jni_sig!("(I)V"), &[JValue::Int(outcome as i32)]).map(|_| ())
    })
}
