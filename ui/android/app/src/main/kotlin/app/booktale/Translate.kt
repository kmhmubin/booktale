package app.booktale

import com.google.mlkit.common.model.DownloadConditions
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.Translator
import com.google.mlkit.nl.translate.TranslatorOptions
import io.flutter.plugin.common.MethodChannel

/**
 * Reader Translate (Figma 3.74) with ML Kit: on the phone, after a one-time model download per language
 * (about 30 MB). Translators are kept per language pair while the app runs.
 */
object Translate {
    private val translators = mutableMapOf<Pair<String, String>, Translator>()

    fun handle(method: String, args: Map<*, *>?, result: MethodChannel.Result) {
        when (method) {
            "translate" -> {
                val from = TranslateLanguage.fromLanguageTag(args?.get("from") as? String ?: "en")
                val to = TranslateLanguage.fromLanguageTag(args?.get("to") as? String ?: "")
                if (from == null || to == null) return result.error("language", "Not a language ML Kit knows", null)
                if (from == to) return result.success(args?.get("text"))
                val t = translators.getOrPut(from to to) {
                    Translation.getClient(TranslatorOptions.Builder().setSourceLanguage(from).setTargetLanguage(to).build())
                }
                t.downloadModelIfNeeded(DownloadConditions.Builder().build())
                    .onSuccessTask { t.translate(args?.get("text") as String) }
                    .addOnSuccessListener { result.success(it) }
                    .addOnFailureListener { result.error("failed", it.message, null) }
            }
            else -> result.notImplemented()
        }
    }

    fun close() {
        translators.values.forEach { it.close() }
        translators.clear()
    }
}
