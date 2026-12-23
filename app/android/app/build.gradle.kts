import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Store builds (tool/build_native.sh sets UNICOU_STORE_BUILD=1) must be signed with the upload key and ship with
// Firebase; a plain local `flutter build` keeps the debug-key / no-push fallbacks.
val storeBuild = System.getenv("UNICOU_STORE_BUILD") == "1"

// Upload key (app/README.md, 上架打包): android/key.properties, gitignored, names the keystore and its passwords.
val keystoreProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) FileInputStream(f).use { load(it) }
}

fun keystoreProperty(name: String): String =
    keystoreProperties.getProperty(name)?.takeIf { it.isNotBlank() }
        ?: throw GradleException("android/key.properties has no $name (see app/README.md, 上架打包)")

android {
    namespace = "com.cycleuni.unicou"
    // flutter_local_notifications 23 (class reminders, C-FBK-02) compiles against API 37.
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Required by flutter_local_notifications for scheduled notifications on older Android versions.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.cycleuni.unicou"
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
    }

    signingConfigs {
        if (!keystoreProperties.isEmpty()) {
            create("release") {
                // A relative storeFile is resolved from android/app.
                storeFile = file(keystoreProperty("storeFile"))
                storePassword = keystoreProperty("storePassword")
                keyAlias = keystoreProperty("keyAlias")
                keyPassword = keystoreProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = when {
                !keystoreProperties.isEmpty() -> signingConfigs.getByName("release")
                storeBuild -> throw GradleException(
                    "UNICOU_STORE_BUILD=1 but android/key.properties is missing: a store build must be signed with " +
                        "the upload key (see app/README.md, 上架打包).",
                )
                // Local release builds only (`flutter run --release`): Play rejects debug-signed bundles.
                else -> signingConfigs.getByName("debug")
            }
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
    // Google Play in-app updates (PlayUpdates.kt).
    implementation("com.google.android.play:app-update:2.1.0")
    // Passkeys (PasskeySignIn.kt); the second serves Android 13 and older through Play services.
    implementation("androidx.credentials:credentials:1.6.0")
    implementation("androidx.credentials:credentials-play-services-auth:1.6.0")
}

// Push (C-FBK-01, docs/runbook-push.md): the Google Services plugin turns android/app/google-services.json into the
// resources Firebase.initializeApp() reads. The file is per deployment and never committed (.gitignore); without
// it a local build runs with push switched off; a store build (UNICOU_STORE_BUILD=1) stops.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
} else if (storeBuild) {
    throw GradleException(
        "UNICOU_STORE_BUILD=1 but android/app/google-services.json is missing: the store build would ship with push " +
            "off (docs/runbook-push.md).",
    )
}
