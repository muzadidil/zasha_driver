import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

// Baca android/key.properties (gitignored — JANGAN commit). Kalau file tidak
// ada (mis. CI tanpa secrets, atau dev belum setup), keystoreProperties tetap
// kosong dan release fallback ke debug signing supaya build tidak gagal total.
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

// Google Maps API key — dibaca dari android/local.properties (gitignored,
// pola sama dengan zasha_mobile). JANGAN hardcode key di AndroidManifest.
// Isi MAPS_API_KEY=<key> di android/local.properties.
val localProperties = Properties()
val localPropertiesFile = rootProject.file("local.properties")
if (localPropertiesFile.exists()) {
    localProperties.load(FileInputStream(localPropertiesFile))
}
val mapsApiKey = localProperties.getProperty("MAPS_API_KEY") ?: ""

android {
    namespace = "online.zasha.zasha_driver"
    compileSdk = flutter.compileSdkVersion
    // jni (transitive dari path_provider_android 2.3.1) REQUIRE NDK 28.
    // Pin eksplisit supaya Flutter SDK default (yang lebih lama) gak override.
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Core library desugaring — required oleh flutter_local_notifications
        // (pakai java.time di internal-nya, sementara minSdk app mengikuti Flutter).
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "online.zasha.zasha_driver"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Inject Google Maps API key ke AndroidManifest placeholder.
        manifestPlaceholders["mapsApiKey"] = mapsApiKey
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // key.properties ada → sign pakai upload-keystore.jks (rilis Play
            // Store). Kalau tidak ada (mis. checkout baru belum setup
            // key.properties) → fallback debug signing supaya `flutter run
            // --release` tetap jalan tanpa error.
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Pair dgn isCoreLibraryDesugaringEnabled di compileOptions di atas.
    // Versi 2.0.4+ wajib untuk plugin flutter_local_notifications terbaru.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.0.4")
}
