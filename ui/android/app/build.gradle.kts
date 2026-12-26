import java.util.Properties
import java.net.URI
import java.security.MessageDigest

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Dropbox sync (docs/sync.md): the app key from android/local.properties (`dropbox.appKey=…`) or DROPBOX_APP_KEY.
// Not a secret (PKCE has none), but each build registers its own app, so it stays out of the repo.
val dropboxKey: String = Properties().apply {
    rootProject.file("local.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) }
}.getProperty("dropbox.appKey") ?: System.getenv("DROPBOX_APP_KEY") ?: ""

// Trackers (Settings › Tracking): each service's OAuth client id, from local.properties
// `tracker.<service>.clientId=…` or TRACKER_<SERVICE>_CLIENT_ID. A missing one hides that sign-in.
// Hoshika only registers confidential clients, so its `tracker.hoshika.clientSecret` (TRACKER_HOSHIKA_CLIENT_SECRET)
// goes into debug builds only: anything built into an APK can be read out of it, so release builds carry no
// secret and the app hides Hoshika until Hoshika lets apps sign in with PKCE alone (no secret).
val localProps = Properties().apply {
    rootProject.file("local.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) }
}
val trackerIds: Map<String, String> = listOf("anilist", "myanimelist", "mangabaka", "novilist", "hardcover", "hoshika").associateWith {
    localProps.getProperty("tracker.$it.clientId") ?: System.getenv("TRACKER_${it.uppercase()}_CLIENT_ID") ?: ""
}
val trackerSecrets: Map<String, String> = listOf("hoshika").associateWith {
    localProps.getProperty("tracker.$it.clientSecret") ?: System.getenv("TRACKER_${it.uppercase()}_CLIENT_SECRET") ?: ""
}

android {
    namespace = "app.booktale"
    compileSdk = flutter.compileSdkVersion
    buildFeatures { resValues = true } // dropbox_key
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "app.booktale"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["dropboxScheme"] = "db-" + dropboxKey.ifEmpty { "none" }
        resValue("string", "dropbox_key", dropboxKey)
        trackerIds.forEach { (service, id) -> resValue("string", "tracker_$service", id) }
        trackerSecrets.keys.forEach { service -> resValue("string", "tracker_${service}_secret", "") }
    }

    // Pack only the ABIs flutter asked for (flutter run / --target-platform pass target-platform), so
    // plugin libraries for other ABIs don't fill the test phone. Without the property, nothing is dropped.
    (project.findProperty("target-platform") as String?)?.split(",")?.let { asked ->
        val abis = mapOf("android-arm64" to "arm64-v8a", "android-arm" to "armeabi-v7a", "android-x64" to "x86_64", "android-x86" to "x86")
        packaging { jniLibs { excludes += abis.filterKeys { it !in asked }.values.map { "lib/$it/**" } } }
    }

    // Release signing: android/key.properties (never committed) with storeFile, storePassword, keyAlias, keyPassword.
    val keyProps = Properties().apply {
        rootProject.file("key.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) }
    }
    if (!keyProps.isEmpty) signingConfigs.create("release") {
        storeFile = file(keyProps.getProperty("storeFile"))
        storePassword = keyProps.getProperty("storePassword")
        keyAlias = keyProps.getProperty("keyAlias")
        keyPassword = keyProps.getProperty("keyPassword")
    }

    buildTypes {
        debug {
            trackerSecrets.forEach { (service, secret) -> resValue("string", "tracker_${service}_secret", secret) }
        }
        release {
            // Without a key the build is debug-signed: fine for trying out, never for sharing.
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// sherpa-onnx (Apache-2.0) runs the Kokoro voice on the phone. Pinned to 1.13.x: 2.0 dropped espeak-ng, which
// Kokoro needs to say words outside a fixed lexicon (names in novels). Its AAR isn't on Maven Central, and at 42 MB
// it stays out of git: fetched once from the official GitHub release and checked against the published SHA-256.
val sherpaAar = file("libs/sherpa-onnx-static-link-onnxruntime-1.13.8.aar")
if (!sherpaAar.exists()) {
    sherpaAar.parentFile.mkdirs()
    val url = "https://github.com/k2-fsa/sherpa-onnx/releases/download/v1.13.8/${sherpaAar.name}"
    val tmp = File(sherpaAar.path + ".part")
    URI(url).toURL().openStream().use { input -> tmp.outputStream().use { input.copyTo(it) } }
    val sha = MessageDigest.getInstance("SHA-256").digest(tmp.readBytes()).joinToString("") { "%02x".format(it) }
    check(sha == "b22c3fc1b6a45666d28892bb2f7694beeb77a8362d7ebd77c1a5431ec9435471") { "sherpa-onnx AAR checksum mismatch: $sha" }
    tmp.renameTo(sherpaAar)
}

dependencies {
    implementation(files(sherpaAar))
    implementation("androidx.media3:media3-exoplayer:1.11.1")
    implementation("androidx.media3:media3-session:1.11.1")
    implementation("androidx.work:work-runtime:2.10.1")
    implementation("androidx.biometric:biometric:1.1.0")
    implementation("com.google.android.gms:play-services-auth:21.4.0") // Sync: Drive AuthorizationClient (Figma 7.34)
    implementation("com.google.mlkit:translate:17.0.3") // reader Translate (Figma 3.74): on-device models
}
