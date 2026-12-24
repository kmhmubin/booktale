# WorkManager opens its Room database by reflecting on the generated WorkDatabase_Impl's no-argument
# constructor; R8 removed it and release builds crashed at launch (24 Dec 2026).
-keep class * extends androidx.room.RoomDatabase { <init>(); }
