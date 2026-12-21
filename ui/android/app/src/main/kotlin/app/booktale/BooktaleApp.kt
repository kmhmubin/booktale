package app.booktale

import android.app.Application

/** Connects the Booktale folder before anything (the app or a background download) opens the library. */
class BooktaleApp : Application() {
    override fun onCreate() {
        super.onCreate()
        Folder.setup(this)
    }
}
