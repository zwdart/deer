allprojects {
    repositories {
        // CI 注入 Maven Central 镜像，规避 GitHub Actions 共享出口 IP 的 429 限流
        System.getenv("MAVEN_CENTRAL_MIRROR")?.takeIf { it.isNotBlank() }?.let {
            maven { url = uri(it) }
        }
        google()
        // Flutter 引擎产物（io.flutter:flutter_embedding_release 等）只在 Flutter
        // 官方 Maven 仓库发布，Maven Central 上没有；缺少它会导致插件模块解析
        // releaseRuntimeClasspath 时落到 repo.maven.apache.org 并被限流。
        maven { url = uri("https://storage.googleapis.com/download.flutter.io/") }
        mavenCentral()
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

subprojects {
    if (!state.executed) {
        afterEvaluate {
            val android = project.extensions.findByName("android") ?: return@afterEvaluate
            val methods = android.javaClass.methods
            val compileSdkVersion = methods.firstOrNull {
                it.name == "compileSdkVersion" &&
                    it.parameterTypes.size == 1 &&
                    (it.parameterTypes[0] == Int::class.javaPrimitiveType || it.parameterTypes[0] == Integer::class.java)
            }
            try {
                if (compileSdkVersion != null) {
                    compileSdkVersion.invoke(android, 36)
                } else {
                    methods.firstOrNull {
                        it.name == "setCompileSdk" &&
                            it.parameterTypes.size == 1 &&
                            (it.parameterTypes[0] == Int::class.javaPrimitiveType || it.parameterTypes[0] == Integer::class.java)
                    }?.invoke(android, 36)
                }
            } catch (_: Exception) {
                // compileSdk was already locked by another plugin; leave it unchanged.
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
