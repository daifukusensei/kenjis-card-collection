plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.daifukusensei.kenjis_card_collection"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.daifukusensei.kenjis_card_collection"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // 24 (Android 7): google_mlkit_text_recognition and camera need >= 21;
        // 24 keeps drift/sqlite3 and modern TLS for TCGdex without extra shims.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Android lint's release-only "lintVital" pass crashes inside lint itself
    // (NoSuchMethodError in JavaDocParser) on the camera_android_camerax and
    // image_picker_android sources (2026-12-06, AGP with Flutter 3.50.2).
    // flutter analyze and the tests are this project's checks.
    lint {
        checkReleaseBuilds = false
    }

    buildTypes {
        release {
            // The debug key of the PC that builds it: no APK is published, everyone
            // builds their own. An update must be built with the same key.
            signingConfig = signingConfigs.getByName("debug")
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

dependencies {
    // Japanese script for ML Kit text recognition (it also reads Latin), used
    // for card scanning. The plugin bundles only Latin by default.
    implementation("com.google.mlkit:text-recognition-japanese:16.0.1")
}
