plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.vpnclient.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    defaultConfig {
        applicationId = "com.vpnclient.app"
        // VpnService требует минимум API 21
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // minifyEnabled ВЫКЛЮЧЕН — это и вызывало ошибку:
            // shrinkResources нельзя включать без minifyEnabled
            isMinifyEnabled = false
            isShrinkResources = false
            // Подпись debug ключом для тестового APK
            signingConfig = signingConfigs.getByName("debug")
        }
        debug {
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Coroutines для SingBoxVpnService
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.7.3")
}
