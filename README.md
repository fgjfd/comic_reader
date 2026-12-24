# 鲸阅 (JingYue) — 本地漫画 / PDF / 电子书阅读器

一个基于 Flutter 的阅读应用，支持 **图片漫画（ZIP/CBZ/在线源）**、**PDF**、**EPUB**、**TXT**。
书籍保存在本机；另提供可选的在线漫画源（漫蛙1）将公开章节下载到书架后离线阅读；更新包托管在 GitHub Releases。

## 功能

### 阅读
- **图片漫画**：竖向连续滚动（默认）/ 横向翻页（左翻 LTR / 右翻 RTL，适合日漫港漫）；
  横向模式支持双指缩放、双击放大/还原，2 倍分辨率解码保证放大清晰。
- **漫画画质与增强**（阅读偏好中设置）：解码清晰度 标准 1x / 高清 1.5x / 超清 2x，
  滤镜质量中等/高；支持亮度、对比度、饱和度、黑白（灰度）、反色（负片）调节与一键重置，
  类似 Mihon/Tachiyomi 的色彩增强；支持在横向/竖向漫画与固定版式 EPUB 漫画中生效。
- **PDF**：pdfrx 原生矢量实时渲染，默认 1:1 物理像素清晰度（可调 0.8x–2.0x 超采样）；
  长页自动分块渲染 + 低清预览 + 高清分块缓存；支持连续滚动 / 点击翻页、密码 PDF；
  **双击页面进入全屏高清缩放查看**（2.5x 分块渲染，支持双指缩放、拖动平移、双击放大/还原）。
- **EPUB**：文本 EPUB 按章渲染，支持字体、字号、行距、两端对齐、字距、背景色、自定义字体导入；
  固定版式 EPUB 自动走图片漫画阅读器；支持章节预存。
- **TXT**：自动识别 UTF-8 / GBK，支持按段落/按行拆分章节、字体排版设置。
- 阅读进度、自动/手动书签、章节切换手势、阅读时长统计、自定义分组/书架排序、多套主题。
- **主题**：默认浅色参考 Mihon/Kotatsu/Suwayomi 的主流方案（近白底 `#FEFBFF` + 蓝色强调 `#0058CA`、默认阅读页纯白）；
  保留暖黄护眼（`#FBF4E4`）、羊皮纸/Kindle 暖黄（`#FBF0D9` + 深棕字 `#3F3323`）、豆沙绿与 Catppuccin/Nord/Dracula/Solarized/Gruvbox 等 20 套主题。
- **界面与手感**：浮动胶囊底部导航栏；书籍/文件夹/列表项统一按压缩放与触觉反馈；
  首页排序 Chips、空状态一键导入；阅读器切章触觉反馈与章节内页码显示；
  PDF 双击全屏高清缩放查看（2.5x 分块渲染、双指缩放、拖动、双击还原）。
- **点击震动开关**：设置页可关闭/开启所有点击、切页、切章与长按震动反馈。
- 已移除旧版“负一页”侧滑面板及其手势设置。

### 在线漫画源
- 入口：首页右上角「在线漫画源」图标 / 「我的 → 在线漫画源」；顶部可切换多个源。
- 已移植（纯 Dart HTTP/HTML/解密，不依赖浏览器）：
  - **漫蛙1–4**（同一公开 API + AES-256-CBC 图片解密）
  - **包子漫画**（HTTP HTML）
  - **拷贝漫画**（HTTP SSR HTML）
  - **漫画1234**（移动 HTTP + 章节跳转跟随）
  - **喜漫漫画**（会员章节锁定识别 + `data-k` 包装密钥 + AES-128-CBC 图片解密）
  - **腾讯动漫**（页面 nonce JS 表达式求值 + DATA 字符移位解码）
- 浏览流程：搜索漫画 → 详情与完整章节列表 → 点章节**在线阅读**（磁盘缓存、首屏预取、章节切换、沿用漫画色彩增强设置）→ 勾选多个章节**下载所选** 或 **下载全本**。
  下载的图片按现有本地目录结构保存，自动加入书架并复用现有进度/书签/缩放/阅读器；同名自动加后缀。
- 只读取公开接口与公开章节，VIP/付费章节标记为锁定并跳过；需要登录/付费的章节会给出提示，不做任何绕过；请支持正版。
- 尚需浏览器/JS 运行时的站点：菠萝包（章节图依赖浏览器 `getPics` 拦截、详情页改版）、快看漫画（详情/图片依赖 `window.__NUXT__` JS 求值）、小包子/B站/G社/好多漫（页面 JS 解密/登录渲染）。
- 源架构：`lib/core/sources/`（`ComicSource` 抽象 + 各站点适配器 + `SourceCache` 在线缓存 + `SourceDownloadService` + `SourceRegistry`）。
- 参考资料：`docs/manga_sources/`（从 `My Project/通用漫画下载器` 复制的爬虫指南、15 个站点参考实现、
  Venera 官方源分析与 LEGAL，仅作学习参考）。

### 导入与存储
- 支持批量导入 `zip` / `cbz` / `epub` / `pdf` / `txt`（含包含 PDF 的 ZIP）。
- 导入支持**后台运行**：进度弹窗可点击「后台运行」或关闭，导入继续执行；
  可再次点击「导入文件」或到「设置 → 传输进度」查看实时进度。
- ZIP 解压后按章节文件夹识别图片；渐进式/一次性两种元数据加载模式。
- 所有数据保存在应用文档目录（JSON + 文件），不依赖数据库。

### 检查更新（只提醒，不直接下载）
- **公开仓库无需任何令牌**（未认证 API 限额 60 次/小时/IP）。
- 启动后静默检查（12 小时缓存）+ 设置页「检查更新」手动强制检查。
- 发现新版本只提示“有新版本可用”，**不展示更新说明**，提供两个选择：
  **夸克网盘下载（推荐，因 GitHub 网速较慢，支持一键复制链接）** 与 **GitHub Release 页面**，
  通过浏览器/网盘 App 打开。
- 不在应用内下载 APK、不校验安装包、不申请“安装未知应用”权限；支持「跳过此版本」。
- 夸克网盘链接集中在 `lib/core/constants/app_links.dart` 的 `kQuarkDownloadUrl`，每次发版记得同步更新为最新分享链接。

## 下载安装

前往 [Releases](https://github.com/fgjfd/comic_reader/releases/latest) 下载最新 APK：

- 文件名格式：`jingyue-v<版本号>-arm64-v8a.apk`
- 仅支持 **arm64-v8a** 设备（Android 7.0+，最低 SDK 24）。

> 更新必须满足：相同签名、相同 applicationId、更高 versionCode。
> 请勿卸载旧版再安装，否则本地书籍数据不会保留（同签名覆盖安装会保留数据）。

## 发版流程

1. 修改 `pubspec.yaml` 版本号，例如 `1.22.0+16`（`+` 后为 versionCode，必须递增）。
2. 构建正式签名包：
   ```bash
   flutter build apk --release
   ```
   产物：`build/app/outputs/flutter-apk/app-release.apk`。
3. 打标签并推送：
   ```bash
   git tag v1.22.0
   git push origin main --tags
   ```
4. 在 GitHub 创建 Release（标签 `v1.22.0`，不要勾选 prerelease），上传 APK 并重命名为
   `jingyue-v1.22.0-arm64-v8a.apk`；更新说明保持简洁（App 更新弹窗不展示说明，只在 GitHub 页面显示）。
5. 把新 APK 上传到夸克网盘，并将最新分享链接更新到 `lib/core/constants/app_links.dart`
   的 `kQuarkDownloadUrl` 后重新发版。
6. App 端读取 `/releases/latest`，用语义化版本比较 `tag_name` 与当前版本，只弹提醒。

## 本地构建与签名

依赖：Flutter 3.41+、JDK 17、Android SDK。

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

### 签名配置（不提交到仓库）

在 `android/key.properties` 写入：

```properties
storePassword=你的密码
keyPassword=你的密码
keyAlias=jingyue
storeFile=jingyue-release.jks
```

并把 `jingyue-release.jks` 放到 `android/app/`。
未配置 `key.properties` 时构建会回退到 debug 签名（仅本地调试，不能用于发布更新）。
**务必备份 keystore 文件与密码**，丢失后将无法覆盖安装升级已发布的版本。

## 项目结构

```
lib/
  main.dart                     应用入口、启动静默更新检查
  core/
    models/comic_model.dart     统一的 Comic/Chapter/ComicImage 模型
    services/update_service.dart GitHub Releases 检查/下载/校验/安装
    themes/                     主题与配色
    utils/                      配置、导入器、书签、分组、统计等
  presentation/
    pages/                      首页、历史、我的、设置、各格式阅读器
    widgets/                    通用组件（含更新弹窗）
android/                        Android 工程（签名配置、INTERNET 权限）
```
