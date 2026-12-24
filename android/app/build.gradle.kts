import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

val releaseBuildRequested = gradle.startParameter.taskNames.any {
    it.contains("release", ignoreCase = true)
}

if (releaseBuildRequested) {
    if (!keystorePropertiesFile.exists()) {
        throw GradleException(
            "Berkas android/key.properties tidak ditemukan. Rilis tidak dapat ditandatangani; " +
                "siapkan key.properties dan keystore rilis di luar repo."
        )
    }
    val requiredKeys = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
    val missingKeys = requiredKeys.filter {
        keystoreProperties.getProperty(it).isNullOrBlank()
    }
    if (missingKeys.isNotEmpty()) {
        throw GradleException(
            "android/key.properties tidak memuat properti wajib: ${missingKeys.joinToString()}"
        )
    }
    val storeFilePath = keystoreProperties.getProperty("storeFile").trim()
    if (!file(storeFilePath).exists()) {
        throw GradleException(
            "File keystore rilis tidak ditemukan: $storeFilePath. " +
                "Pastikan path absolut keystore di key.properties benar."
        )
    }
}

android {
    namespace = "com.posarus.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "30.0.16248370"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.posarus.app"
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
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile").trim())
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            // Wajib memakai keystore rilis; jangan fallback diam-diam ke debug.
            signingConfig = signingConfigs.getByName("release")
        }
    }

    // Dua aplikasi dari satu repo: `owner` (O&A, DB Utama) dan `cw`
    // (Kasir/Gudang, berkas temp). `default-flavor: owner` di pubspec membuat
    // `flutter run/build` tanpa --flavor tetap membangun aplikasi O&A.
    buildFeatures {
        // AGP 9 mematikan resValue flavor secara bawaan.
        resValues = true
    }
    flavorDimensions += "app"
    productFlavors {
        create("owner") {
            dimension = "app"
            applicationId = "com.posarus.app"
            resValue("string", "app_name", "Posarus")
        }
        create("cw") {
            dimension = "app"
            applicationId = "com.posarus.cw"
            resValue("string", "app_name", "Posarus Kasir dan Gudang")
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
