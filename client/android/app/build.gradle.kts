import java.util.Base64
import java.io.File
import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val signingProperties = Properties()
val signingPropertiesFile = rootProject.file("keystore.properties")
if (signingPropertiesFile.exists()) {
    FileInputStream(signingPropertiesFile).use(signingProperties::load)
}

fun signingValue(name: String): String? =
    System.getenv(name)?.takeIf { it.isNotBlank() }
        ?: signingProperties.getProperty(name)?.takeIf { it.isNotBlank() }

val releaseStoreFile = signingValue("XINGCHEN_KEYSTORE_PATH")
    ?: signingValue("storeFile")
val releaseStorePassword = signingValue("XINGCHEN_KEYSTORE_PASSWORD")
    ?: signingValue("storePassword")
val releaseKeyAlias = signingValue("XINGCHEN_KEY_ALIAS")
    ?: signingValue("keyAlias")
val releaseKeyPassword = signingValue("XINGCHEN_KEY_PASSWORD")
    ?: signingValue("keyPassword")
val releaseStore = releaseStoreFile?.let { path ->
    val candidate = File(path)
    if (candidate.isAbsolute) candidate else rootProject.file(path)
}
val releaseSigningReady = releaseStore != null &&
    !releaseStorePassword.isNullOrBlank() &&
    !releaseKeyAlias.isNullOrBlank() &&
    !releaseKeyPassword.isNullOrBlank()
val isReleaseTask = gradle.startParameter.taskNames.any {
    it.contains("Release", ignoreCase = true)
}
if (isReleaseTask && !releaseSigningReady) {
    throw GradleException(
        "Release signing is not configured. Set XINGCHEN_KEYSTORE_PATH, " +
            "XINGCHEN_KEYSTORE_PASSWORD, XINGCHEN_KEY_ALIAS and " +
            "XINGCHEN_KEY_PASSWORD, or create android/keystore.properties."
    )
}

if (releaseSigningReady) {
    android.signingConfigs.create("release") {
        storeFile = releaseStore
        storeType = "JKS"
        storePassword = releaseStorePassword
        keyAlias = releaseKeyAlias
        keyPassword = releaseKeyPassword
    }
}

android {
    namespace = "top.syncwe.xingchen"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "top.syncwe.xingchen"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        val sourcePreview = project.findProperty("dart-defines")?.toString().orEmpty()
            .split(',').any {
                String(Base64.getDecoder().decode(it), Charsets.UTF_8) == "XINGCHEN_SOURCE_PREVIEW=true"
            }
        require(System.getenv("XINGCHEN_SOURCE_PREVIEW") != "1" || sourcePreview) {
            "Preview builds require --dart-define=XINGCHEN_SOURCE_PREVIEW=true"
        }
        if (sourcePreview) applicationIdSuffix = ".preview"
        manifestPlaceholders["appTitle"] = if (sourcePreview) "星辰预览" else "星辰"
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            signingConfig = if (releaseSigningReady) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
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
    testImplementation("junit:junit:4.13.2")
    val media3 = "1.9.2"
    implementation("androidx.media3:media3-exoplayer:$media3")
    implementation("androidx.media3:media3-exoplayer-hls:$media3")
    implementation("androidx.media3:media3-exoplayer-dash:$media3")
    implementation("androidx.media3:media3-common:$media3")
    implementation("androidx.media3:media3-datasource-okhttp:$media3")
    implementation("androidx.media3:media3-ui:$media3")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("org.jellyfin.media3:media3-ffmpeg-decoder:1.9.0+1")
}

// Local JVM tests use the JDK's loopback HTTP server, absent from the Android boot classpath.
tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
    if (name.endsWith("UnitTestKotlin")) compilerOptions.noJdk.set(false)
}
