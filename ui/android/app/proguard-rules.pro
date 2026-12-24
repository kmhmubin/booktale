# WorkManager opens its Room database by reflecting on the generated WorkDatabase_Impl's no-argument
# constructor; R8 removed it and release builds crashed at launch (24 Dec 2026).
-keep class * extends androidx.room.RoomDatabase { <init>(); }

# Rust (libbt_ffi.so) calls into these classes over JNI by name (Folder.has/commit/…, Rust* natives); R8 can't
# see those calls, so it must not rename or drop anything in the app's own package.
-keep class app.booktale.** { *; }
