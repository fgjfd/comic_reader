# 鲸阅 - Android 打包说明

## 快速开始

```bash
# 默认构建（已固化 arm64-v8a，无需任何参数）
flutter build apk --release

# 推荐：正式发布版（混淆 + 符号表，体积更小）
flutter build apk --release --obfuscate --split-debug-info=build/symbols
```

产物位置：`build/app/outputs/flutter-apk/app-release.apk`

| 命令 | APK 大小 | 说明 |
|---|---|---|
| `flutter build apk --release` | ~27.5 MB | 默认构建，含 PDFium PDF 引擎 |
| 上述 + `--obfuscate` | ~26.2 MB | 代码混淆，`libapp.so` 再减 ~1.3 MB |

---

## 为什么默认只打包 arm64

现代 Android 设备（2017 年之后发布）几乎全部是 64 位，armeabi-v7a / x86_64 架构已经淘汰。
只打 arm64 可将 APK 体积减小约 **10 MB**（见下文体积构成）。

### 体积构成分析（arm64 单架构）

| 组件 | 大小 | 说明 |
|---|---|---|
| `libflutter.so` | ~10.8 MB | Flutter 引擎，固定成本，无法削减 |
| `libapp.so` | ~7.8-9.1 MB | Dart 编译后的应用代码（混淆后更小） |
| `libpdfium.so` | ~6.1 MB | PDF 渲染引擎（pdfrx 依赖） |

**注意**：`libpdfium.so` 由 `pdfium_dart` 通过 **Dart native assets hook** 在构建时从
GitHub 下载打包，它**不遵守** Gradle 的 `abiFilters`，如果不对它做处理，
会把 arm64 / armeabi-v7a / x86_64 三个架构的 PDFium 全部打进 APK（多出 ~10 MB）。

---

## 配置固化位置（已配置好，一般无需改动）

### 1. `android/settings.gradle.kts` — 默认只编译 arm64

```kotlin
gradle.beforeProject {
    if (name == "app") {
        setProperty("target-platform", "android-arm64")
    }
}
```

**为什么需要这个钩子**：`flutter build` 命令会显式向 Gradle 传递
`-Ptarget-platform=android-arm,android-arm64,android-x64`（命令行参数优先级高于
`gradle.properties`），因此无法通过 `gradle.properties` 固化。此钩子在项目配置前
强制覆盖为仅 `android-arm64`。

### 2. `android/app/build.gradle.kts` — 双保险

```kotlin
defaultConfig {
    ndk { abiFilters += listOf("arm64-v8a") }   // 过滤原生库 ABI
}
packaging {
    jniLibs {
        // pdfium_dart 的 native assets hook 不走 abiFilters，这里强制排除多余 ABI
        excludes += setOf(
            "lib/armeabi-v7a/libpdfium.so",
            "lib/x86_64/libpdfium.so",
        )
    }
}
```

---

## 注意事项

### ⚠️ 不要手动传多平台参数

```bash
# ❌ 错误：会覆盖默认配置，重新触发全平台构建
flutter build apk --release --target-platform android-arm,android-arm64

# ✅ 正确：只打 arm64（或完全不传，默认就是 arm64）
flutter build apk --release
flutter build apk --release --target-platform android-arm64
```

### ⚠️ Windows 上 32 位 AOT 编译会崩溃

`dart2aot` 在 Windows 上编译 `android-arm`（32 位）目标时可能崩溃，报错：

```
Target android_aot_release_android-arm failed:
Exception: AOT snapshotter exited with code -1073741819
```

这是 Flutter 工具链在 Windows 上的已知环境问题，不是项目代码问题。
由于默认已锁定 arm64，正常打包不会触发；**切勿**手动传入包含
`android-arm` 的平台列表。

### ⚠️ 混淆构建务必保留符号表

使用 `--obfuscate` 后，崩溃堆栈中的类名/方法名会被混淆，定位问题需要符号表：

- 构建时指定 `--split-debug-info=build/symbols`（命令已包含）
- `build/symbols` 目录**不要删除**，出问题时应提交保留

### ⚠️ 当前使用 debug 签名

`android/app/build.gradle.kts` 中 `release` 构建类型目前使用
`signingConfigs.getByName("debug")`（debug 签名），方便直接安装测试。

**正式上架前必须**：
1. 生成 release keystore：`keytool -genkey -v -keystore release.keystore -alias comic -keyalg RSA -keysize 2048 -validity 10000`
2. 在 `android/key.properties` 配置签名信息
3. 修改 `build.gradle.kts` 的 `signingConfigs` 指向 release 签名

### 兼容 32 位设备的取舍

本配置只支持 arm64-v8a 设备。如需兼容 32 位老设备：

1. 删除 `android/settings.gradle.kts` 中的 `beforeProject` 钩子
2. 删除 `android/app/build.gradle.kts` 中 `ndk { abiFilters }` 与 `packaging { jniLibs }`
3. APK 体积会回到 ~37 MB

### 版本号管理

版本号在 `pubspec.yaml` 中维护：

```yaml
version: 1.0.0+1   # 格式：<versionName>+<versionCode>
```

修改后无需改 Android 配置，Gradle 会自动读取。

### Play 商店上架建议

上架 Google Play 建议改用 App Bundle（AAB），由商店按设备架构分发，用户下载更小：

```bash
flutter build appbundle --release --obfuscate --split-debug-info=build/symbols
```

---

## 验证打包结果

```powershell
# 检查 APK 内包含的架构（应只有 arm64-v8a）
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::OpenRead("build\app\outputs\flutter-apk\app-release.apk")
$zip.Entries | Where-Object { $_.FullName -like 'lib/*' } | Select-Object -ExpandProperty FullName
$zip.Dispose()
```

正常输出应只有 3 个文件（均在 `lib/arm64-v8a/` 下）：

```
lib/arm64-v8a/libapp.so
lib/arm64-v8a/libflutter.so
lib/arm64-v8a/libpdfium.so
```

若出现 `lib/armeabi-v7a/` 或 `lib/x86_64/` 目录，说明 ABI 过滤失效，检查上面的配置。

---

## 常见问题

**Q: 构建失败提示 AOT snapshotter exited with code -1073741819？**
A: 确认没有手动传多平台 `--target-platform` 参数，默认配置只编译 arm64 不会触发。

**Q: 为什么 APK 有 27 MB，别的 App 才 10 MB？**
A: Flutter 引擎（10.8 MB）+ PDFium PDF 引擎（6.1 MB）是主要成本，
这是使用 Flutter + PDF 渲染功能的必要开销。漫画/EPUB 阅读核心功能不依赖 WebView 等更大组件。

**Q: 修改了代码后怎么打包？**
A: 直接运行 `flutter build apk --release` 即可，增量构建约 30 秒，全量构建约 2 分钟。
