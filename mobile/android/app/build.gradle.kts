import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing comes from android/key.properties (never committed) or, in CI, from that file written from secrets.
val keyProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

// Google Maps key for the family map: MAPS_API_KEY in android/local.properties (never committed) or the
// HALLY_MAPS_API_KEY environment variable in CI. Without it the map draws blank; the list under it still works.
val mapsApiKey: String = Properties().run {
    val file = rootProject.file("local.properties")
    if (file.exists()) file.inputStream().use { load(it) }
    getProperty("MAPS_API_KEY") ?: System.getenv("HALLY_MAPS_API_KEY") ?: ""
}

android {
    namespace = "app.hally.hally"
    // Plugins such as receive_sharing_intent need API 37 to compile; minSdk and targetSdk stay on Flutter's defaults.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // flutter_local_notifications needs java.time on older Android versions.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Working name; change before the first store upload if the brand changes (trademark check pending).
        applicationId = "app.hally"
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
        manifestPlaceholders["mapsApiKey"] = mapsApiKey
    }

    signingConfigs {
        if (keyProperties.isNotEmpty()) {
            create("release") {
                storeFile = file(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Without key.properties the release build is debug-signed: fine for local tests, rejected by Play.
            signingConfig = if (keyProperties.isNotEmpty()) signingConfigs.getByName("release") else signingConfigs.getByName("debug")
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

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // Ebeveyn kilidi (local_auth) shows the system biometric prompt from a FragmentActivity with an AppCompat theme.
    implementation("androidx.appcompat:appcompat:1.7.0")
    // On-phone text reading for the vaccine card and test results (model comes with Google Play services).
    implementation("com.google.android.gms:play-services-mlkit-text-recognition:19.0.1")
}

// Firebase settings for push. The file comes from the Firebase console and is kept out of git (public repo);
// without it the app builds and runs, only without push.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}
