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
        // 阿里云镜像优先（国内可达，包含 google 与 mavenCentral 内容）
        maven { url = uri("https://maven.aliyun.com/repository/google") }
        maven { url = uri("https://maven.aliyun.com/repository/public") }
        // 官方仓库兜底（网络可用时生效）
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "8.11.1" apply false
    id("org.jetbrains.kotlin.android") version "2.2.20" apply false
}

include(":app")

// 默认只打包 arm64-v8a：
// flutter build 命令会显式传入 -Ptarget-platform=android-arm,android-arm64,android-x64
// （优先级高于 gradle.properties），这里在项目配置前强制覆盖为仅 android-arm64，
// 避免 32 位 AOT 编译（Windows 上 dart2aot 编译 android-arm 会崩溃）并减小 APK 体积。
gradle.beforeProject {
    if (name == "app") {
        setProperty("target-platform", "android-arm64")
    }
}
