import java.io.FileInputStream
import java.util.Properties
import java.util.Base64

plugins {
    id("com.android.application")
    // 红果的取流/解密核心是 Kotlin 写的（api/playback/*.kt），必须启用 Kotlin 插件
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 仅显式 -PsmokeBuild=true 启用独立本机小测包。
val smokeBuildValue = providers.gradleProperty("smokeBuild").orElse("false").get()
require(smokeBuildValue == "true" || smokeBuildValue == "false") {
    "smokeBuild must be true or false"
}
val smokeBuild = smokeBuildValue == "true"
if (smokeBuild) {
    androidComponents.onVariants { variant ->
        variant.sources.manifests.addStaticManifestFile("src/smoke/AndroidManifest.xml")
    }
}
val dartDefines = providers.gradleProperty("dart-defines").orElse("").get()
    .split(',').filter { it.isNotBlank() }
val smokeDefinePrefix = "XC_SMOKE="
val otherDefines = dartDefines.filterNot {
    String(Base64.getDecoder().decode(it), Charsets.UTF_8).startsWith(smokeDefinePrefix)
}
require(smokeBuild || otherDefines.size == dartDefines.size) {
    "XC_SMOKE is controlled by -PsmokeBuild=true"
}
if (smokeBuild) {
    val flag = Base64.getEncoder().encodeToString("XC_SMOKE=true".toByteArray(Charsets.UTF_8))
    extensions.extraProperties.set("dart-defines", (otherDefines + flag).joinToString(","))
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseSigning = keystorePropertiesFile.exists()
if (hasReleaseSigning) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "top.syncwe.sw_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // 红果 api 包用到 java.time / Base64 等 API 17 特性，抬到 17
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "top.syncwe.sw_app"
        if (smokeBuild) applicationIdSuffix = ".smoke"
        manifestPlaceholders["appLabel"] = if (smokeBuild) "星辰小测" else "星辰"
        manifestPlaceholders["appAllowBackup"] = if (smokeBuild) "false" else "true"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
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
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }

    // 红果 assets/upstream.json 里的 META-INF 声明会撞车
    packaging {
        resources.excludes += "/META-INF/{AL2.0,LGPL2.1}"
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // ---- 红果短剧取流核心的依赖 ----
    // okhttp: Client.java / Http.java 的 HTTP 客户端
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    // bouncycastle: Sm3.java / AesV3.kt 的国密 SM3 + AES
    implementation("org.bouncycastle:bcprov-jdk18on:1.79")
    // desugaring: java.time 等新 API 在低版本 Android 上可用
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}

flutter {
    source = "../.."
}
