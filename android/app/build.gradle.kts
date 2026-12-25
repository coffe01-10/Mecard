import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKeystore = keystorePropertiesFile.exists()
if (hasReleaseKeystore) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "dev.mecard.mecard"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.mecard.mecard"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                    ?: error("android/key.properties 缺少 keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                    ?: error("android/key.properties 缺少 keyPassword")
                storeFile = keystoreProperties.getProperty("storeFile")?.let { file(it) }
                    ?: error("android/key.properties 缺少 storeFile")
                storePassword = keystoreProperties.getProperty("storePassword")
                    ?: error("android/key.properties 缺少 storePassword")
            }
        }
    }

    buildTypes {
        release {
            // 仅在存在 android/key.properties 时启用正式签名；未配置时保持未签名，不再回退使用 debug 密钥。
            if (hasReleaseKeystore) {
                signingConfig = signingConfigs.getByName("release")
            } else {
                logger.warn("未检测到 android/key.properties，release 构建将保持未签名状态；本地正式签名前请先配置 keystore。")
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
