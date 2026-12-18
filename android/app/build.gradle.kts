plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

import java.io.FileInputStream
import java.util.Properties

val comicTest = providers.gradleProperty("comicTest").orElse(providers.environmentVariable("COMIC_TEST_BUILD")).orNull == "true"

// 正式版簽名：android/key.properties（本機檔案，不進版控）指向發行 keystore。
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "com.yg.bilimanga_reader"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = if (comicTest) "com.yg.bilimanga_tester" else "com.yg.bilimanga_reader"
        manifestPlaceholders["appLabel"] = if (comicTest) "漫畫庫·測試" else "漫畫庫"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // webview_flutter_android 的内置 lint 检查在 AGP 9 上会崩（JavaDocParser NoSuchMethodError），
    // 只影响 lintVitalRelease，跟产物无关，直接关掉。
    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }

    signingConfigs {
        if (!comicTest && keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            // 測試版用本機 debug 憑證；正式版用 key.properties 裡的發行憑證。
            if (comicTest) {
                signingConfig = signingConfigs.getByName("debug")
            } else if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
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
    implementation("me.zhanghai.android.libarchive:library:1.1.6")
    implementation("androidx.webkit:webkit:1.15.0")
}
