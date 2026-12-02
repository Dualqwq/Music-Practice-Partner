plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "cn.xianyin.xianyin"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion
    externalNativeBuild {
        cmake {
            path = file("../../native/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        externalNativeBuild {
            cmake { arguments += "-DANDROID_STL=c++_shared" }
        }
        // Existing devices recognize updates by this ID and the original signing certificate.
        applicationId = "cn.xianyin.xianyin"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    val releaseStore = providers.environmentVariable("XIANZHUN_ANDROID_STORE_FILE").orNull
    if (releaseStore != null) {
        signingConfigs.create("upgradeRelease") {
            storeFile = file(releaseStore)
            storePassword = providers.environmentVariable("XIANZHUN_ANDROID_STORE_PASSWORD").get()
            keyAlias = providers.environmentVariable("XIANZHUN_ANDROID_KEY_ALIAS").get()
            keyPassword = providers.environmentVariable("XIANZHUN_ANDROID_KEY_PASSWORD").get()
        }
    }

    buildTypes {
        release {
            // Earlier distributed APKs used this machine's debug certificate.
            // The packaging script verifies the public certificate before delivery.
            signingConfig = signingConfigs.getByName(if (releaseStore == null) "debug" else "upgradeRelease")
        }
    }
}

flutter {
    source = "../.."
}
