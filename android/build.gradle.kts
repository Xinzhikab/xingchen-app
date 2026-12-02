allprojects {
    repositories {
        // 国内镜像优先，避免 dl.google.com 直连超时
        maven("https://maven.aliyun.com/repository/google")
        maven("https://maven.aliyun.com/repository/public")
        maven("https://mirrors.cloud.tencent.com/nexus/repository/maven-public/")
        google()
        mavenCentral()
    }
}

// file_picker 等插件自身按 compileSdk 34 编译，但它们依赖的
// flutter_plugin_android_lifecycle 要求 36，会在 checkReleaseAarMetadata 失败。
// 统一把所有子模块的 compileSdk 抬到 36（反射调用，兼容不同 AGP 版本）。
// 注意顺序：必须在 evaluationDependsOn 之前注册 afterEvaluate。
subprojects {
    afterEvaluate {
        val ext = extensions.findByName("android") ?: return@afterEvaluate
        val applied = runCatching {
            ext.javaClass
                .getMethod("compileSdkVersion", Int::class.javaPrimitiveType)
                .invoke(ext, 36)
            true
        }.getOrElse {
            runCatching {
                ext.javaClass
                    .getMethod("setCompileSdkVersion", Int::class.javaPrimitiveType)
                    .invoke(ext, 36)
                true
            }.getOrDefault(false)
        }
        println("[compileSdk-patch] ${project.name}: ${if (applied) "36" else "未找到方法"}")
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
