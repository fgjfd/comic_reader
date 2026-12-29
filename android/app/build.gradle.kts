import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

// 正式签名配置（android/key.properties 与 keystore 不提交到仓库）
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseSigning = keystorePropertiesFile.exists()
if (hasReleaseSigning) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.example.comic"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "com.example.comic"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // 只打包 arm64-v8a：现代 Android 设备均为 64 位，
        // 避免 pdfrx 等插件的原生库(如 libpdfium.so)把所有 ABI 都打进 APK，
        // 可减小约 10MB 体积
        ndk {
            abiFilters += listOf("arm64-v8a")
        }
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
            // 优先使用正式签名（与旧版官方发布签名一致，可覆盖升级）；
            // 未配置 android/key.properties 时回退 debug 签名（仅本地调试，不能用于发布更新）。
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    // 只保留 arm64-v8a 的 PDFium 原生库（pdfium_dart 通过 native assets
    // hook 下载 libpdfium.so，不遵守 abiFilters，这里强制排除多余 ABI）
    packaging {
        jniLibs {
            excludes += setOf(
                "lib/armeabi-v7a/libpdfium.so",
                "lib/x86_64/libpdfium.so",
            )
        }
    }

    // 发布构建跳过 Android Lint（本机 lint 分析易触发 Metaspace OOM，不影响打包）
    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }
}

flutter {
    source = "../.."
}
