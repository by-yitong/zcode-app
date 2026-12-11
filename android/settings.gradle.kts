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

// Flutter 的 Gradle 插件会往项目里加自己的引擎 maven 仓库
// (download.flutter.io), repositoriesMode 若被本机全局配置
// (init script 等) 设成 FAIL_ON_PROJECT_REPOS / PREFER_SETTINGS,
// 插件解析阶段就会以 "repository 'maven' was added by settings file"
// 失败。这里显式钉回默认的 PREFER_PROJECT, 不受本机全局配置影响。
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.PREFER_PROJECT)
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.0.1" apply false
    id("org.jetbrains.kotlin.android") version "2.3.20" apply false
}

include(":app")
