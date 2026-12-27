pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.3.1" apply false
    id("org.jetbrains.kotlin.android") version "2.4.20" apply false
}

include(":app")

// flutter_inappwebview_android 1.1.3 still requests the AGP 8 defaults.
// Keep the plugin's project directory and the shared pub cache untouched.
findProject(":flutter_inappwebview_android")?.let { plugin ->
    val original = plugin.projectDir.resolve("build.gradle")
    val legacy = "getDefaultProguardFile('proguard-android.txt')"
    if (original.isFile && original.readText().contains(legacy)) {
        val script = settingsDir.resolve(".gradle/compat/inappwebview.gradle")
        val patched = original.readText().replace(legacy,
            "getDefaultProguardFile('proguard-android-optimize.txt')")
        script.parentFile.mkdirs()
        if (!script.exists() || script.readText() != patched) script.writeText(patched)
        plugin.buildFileName = script.relativeTo(plugin.projectDir).path
    }
}
