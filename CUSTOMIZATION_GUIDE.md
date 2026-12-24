# 鲸阅 - 可定制元素完全指南

> 本指南列出应用中**所有可以更改的元素**:文字、颜色、图片、字体、尺寸、布局、行为参数。
> 每一项都标注了「文件路径 + 搜索关键词」,在 IDE 中 `Ctrl+F` 定位后修改即可。
> 修改后运行 `flutter run` 或重新打包即可看到效果。

---

## 目录

1. [颜色(全局主题)](#1-颜色全局主题)
2. [界面文字(所有文案)](#2-界面文字所有文案)
3. [图片(封面/图标/占位图)](#3-图片封面图标占位图)
4. [字体与排版](#4-字体与排版)
5. [容器与布局(尺寸/圆角/间距)](#5-容器与布局尺寸圆角间距)
6. [动画与交互](#6-动画与交互)
7. [行为参数(导入/渲染/阅读)](#7-行为参数导入渲染阅读)
8. [文件与存储](#8-文件与存储)

---

## 1. 颜色(全局主题)

**文件**:`lib/core/themes/app_colors.dart`

所有颜色集中在 `AppColorScheme.forMode()` 中,每个主题一个 `case`。
**改任何颜色,只需改这个文件**,全应用生效。

### 1.1 颜色字段一览(每个字段在 6 个主题里各有定义)

| 字段 | 作用 | 示例(白色主题) | 搜索关键词 |
|---|---|---|---|
| `scaffoldBackground` | 页面主背景 | `0xFFF6F4EF` | 同上 |
| `cardBackground` | 卡片/列表项背景 | `0xFFFCFAF5` | 同上 |
| `appBarBackground` | 顶部栏背景 | `0xFFFCFAF5` | 同上 |
| `appBarForeground` | 顶部栏文字/图标 | `0xFF4A4A4A` | 同上 |
| `primaryText` | 主文字 | `0xFF4A4A4A` | 同上 |
| `secondaryText` | 次要文字(副标题/说明) | `0xFF8A8A8A` | 同上 |
| `divider` | 分割线 | `0xFFE6E2D9` | 同上 |
| `iconBackground` | 圆形图标按钮底 | `0xFFECE8DF` | 同上 |
| `iconColor` | 图标颜色 | `0xFF8A8A8A` | 同上 |
| `comicReaderTopBar` | 漫画阅读页浮动顶栏底(半透明) | `Color.fromARGB(153, 220, 210, 187)` | 同上 |
| `comicReaderBackground` | 漫画阅读页背景 | `0xFFF6F4EF` | 同上 |
| `chapterHeaderBackground` | 章节分隔条背景 | `0xFFD6CFBE` | 同上 |
| `chapterHeaderText` | 章节分隔条文字 | `0xFF4A4A4A` | 同上 |
| `accent` | 强调色(按钮/选中/进度) | `0xFF7A9DB6` | 同上 |

### 1.2 新增一套主题

1. `AppThemeMode` 枚举加一项(第 6-24 行)
2. `forMode()` 加一个 `case`(第 93 行起,复制一个现有 case 改颜色)
3. `displayName()` 加中文名(第 203 行起)
4. 偏好页「主题颜色」对话框会自动出现新主题(无需改 UI 代码)

### 1.3 阅读页的独立颜色

| 位置 | 文件 | 关键词 |
|---|---|---|
| 电子书/TXT 阅读正文颜色 | `epub_view_page.dart` / `txt_view_page.dart` | `primaryText` |
| 电子书/TXT 背景 | 同上 | `scaffoldBackground` |
| 漫画阅读页背景 | `comic_view_page.dart` | `comicReaderBackground` |
| 漫画底栏/顶栏 | 同上 | `comicReaderTopBar` / `cardBackground` |
| PDF 阅读背景 | `pdf_view_page.dart` | `scaffoldBackground` |

---

## 2. 界面文字(所有文案)

### 2.1 全局 / 主框架

| 文字 | 当前内容 | 文件 + 关键词 |
|---|---|---|
| 应用标题(AppBar) | 鲸阅 | `main.dart` → `title: const Text('鲸阅')` |
| 底部导航 1 | 首页 | `main.dart` → `label: '首页'` |
| 底部导航 2 | 我的 | `main.dart` → `label: '我的'` |

### 2.2 首页(home_page.dart)

| 文字 | 当前内容 | 关键词 |
|---|---|---|
| 排序菜单标题 | 排序方式 | `'排序方式'` |
| 排序选项 1 | 最新导入 | `'最新导入'` |
| 排序选项 2 | 最早导入 | `'最早导入'` |
| 排序选项 3 | 按文件类型 | `'按文件类型'` |
| 书架图标大小标题 | 书架图标大小 | `'书架图标大小'` |
| 图标大小选项 | 小/中/大 | `const labels = ['小', '中', '大']` |
| 书架标题 | 书架 (N) | `'书架 ('` |
| 分类组标题 | 图集/电子书/文本/PDF | `_BookGroup(label:` |
| 最近阅读标题 | 最近阅读 | `'最近阅读'` |
| 类型角标 | 图集/TXT/电子书/PDF | `label = '图集'`(两处) |
| 已读完角标 | 已读完 | `'已读完'`(两处) |
| 空书架提示 | 还没有导入任何书 | `'还没有导入任何书'` |
| 空书架副提示 | 在"我的"页点击"导入文件" | `'在"我的"页点击"导入文件"'` |
| 长按菜单 | 修改名称/修改封面/删除 | `'修改名称'` 等 |
| 改名对话框 | 修改名称/输入新的漫画名称/取消/保存 | `'输入新的漫画名称'` |
| 删除确认 | 删除确认/确定要删除…吗/删除 | `'删除确认'` |
| 操作提示 | 已改名为《…》/已更新…封面/已删除… | `'已改名为'` 等 |

### 2.3 我的页(profile_page.dart)

| 文字 | 当前内容 | 关键词 |
|---|---|---|
| 页面标题 | 我的 | `title: const Text('我的')` |
| 偏好入口 | 偏好 | `'偏好'` |
| 导入入口 | 导入文件 | `'导入文件'` |
| 导入副标题 | 支持 ZIP 漫画 / EPUB 电子书… | `'支持 ZIP'` |
| 设置入口 | 设置 | `'设置'` |
| 设置副标题 | 应用配置 | `'应用配置'` |
| 导入进度对话框 | 正在导入文件… | `'正在导入文件'` |

### 2.4 偏好页(preferences_page.dart)

| 文字 | 当前内容 | 关键词 |
|---|---|---|
| 页面标题 | 偏好 | `title: const Text('偏好')` |
| 主题颜色 | 主题颜色 | `'主题颜色'` |
| 字体设置 | 字体设置 | `'字体设置'` |
| 阅读偏好 | 阅读偏好 | `'阅读偏好'` |
| TXT 设置 | TXT 设置 | `'TXT 设置'` |
| 各入口副标题 | 主题字体 / 电子书字体… | `subtitle:` |

### 2.5 主题名(app_colors.dart)

| 主题 | 显示名 | 关键词 |
|---|---|---|
| 白色/夜间黑/豆沙绿/淡黄色/羊皮纸/深蓝夜间 | `displayName()` | `return '白色'` 等 |

### 2.6 阅读页

| 位置 | 当前内容 | 文件 + 关键词 |
|---|---|---|
| EPUB/TXT 阅读设置按钮 | 全部在 ⋮ 菜单 | `epub_view_page.dart` → `PopupMenuButton` |
| 漫画顶栏标题 | 第 N 章/N 章 - 图片 x/y | `comic_view_page.dart` → `_buildTitle()` |
| 漫画底栏 | 章节文件夹名 / 上一章 / 下一章 | 同上 → `_buildFloatingBottomBar()` |
| 漫画自动书签名 | 最近阅读: 第 N 章 - 图片 x | 同上 → `'最近阅读: 第'` |
| 书签添加提示 | 书签已添加 | `txt_view_page.dart` / `epub_view_page.dart` → `'书签已添加'` |
| PDF 渲染设置标签 | 清晰度/分块高度/并发数 | `reading_preferences_page.dart` → 对应 label |

### 2.7 详情页(comic_detail_page / epub_detail_page / pdf_detail_page)

| 文字 | 关键词 |
|---|---|
| 继续阅读 / 从第 N 章开始 | `'继续阅读'` |
| 章节列表标题 | `'章节'` |
| 书签标题 | `'书签'` |
| 最近阅读卡标题 | `'最近阅读'` |
| 删除章节确认 | `'删除章节'` |

---

## 3. 图片(封面/图标/占位图)

### 3.1 封面

- 封面由导入自动生成(ZIP 的 cover 目录/第一张图,EPUB 的封面图)
- 用户可在长按菜单「修改封面」手动更换(存为 `cover_<时间戳>.ext`)
- 封面文件位置:应用文档目录 `comics/<书名>/cover.*`

### 3.2 占位图标(无封面时)

| 类型 | 图标 | 文件 + 关键词 |
|---|---|---|
| 图集(ZIP) | `Icons.photo_library_outlined` | `home_page.dart` → `_buildPlaceholder` |
| 电子书 | `Icons.menu_book` | 同上 |
| PDF | `Icons.picture_as_pdf` | 同上 |
| 空书架大图标 | `Icons.auto_stories` | 同上 → `_buildEmpty()` |
| 底部导航 | `Icons.home` / `Icons.person` | `main.dart` |

### 3.3 阅读页图标

| 位置 | 图标 | 文件 |
|---|---|---|
| 漫画返回/设置 | `Icons.arrow_back` 等 | `comic_view_page.dart` |
| EPUB 菜单(⋮) | `Icons.more_vert` | `epub_view_page.dart` |
| 上一章/下一章 | `Icons.chevron_left/right` | 各阅读页 |
| 删除书签 | `Icons.delete_outline` | 详情页 |

---

## 4. 字体与排版

### 4.1 全局 UI 字体大小(主题字体缩放)

- 位置:偏好 → 字体设置 → 主题字体大小
- 范围:0.85 ~ 1.3(在 `font_settings_dialog.dart` 中,关键词 `themeFontScale`)
- 实现:`main.dart` → `MediaQuery.textScaler`(所有非阅读页 UI 缩放)

### 4.2 阅读页字号/行距(用户可在阅读页调节)

| 参数 | 默认值 | 存储字段(app_config.dart) | 调节范围 |
|---|---|---|---|
| 电子书字号 | 17.0 | `epubFontSize` | 12-30(在阅读设置弹层) |
| 电子书行距 | 1.6 | `epubLineHeight` | 1.2-2.4 |
| 字母间距 | 0(关闭) | `epubLetterSpacing` | 0-5 |
| 两端对齐 | 关 | `epubJustify` | 开/关 |
| 正文间距 | 段间距 8 / 行间距 4 | `txt_view_page.dart` 的 `itemBuilder` | 直接改数字 |

### 4.3 字体族

| 位置 | 默认 | 修改点 |
|---|---|---|
| 主题 UI 字体 | 系统默认 | 偏好 → 字体设置 → 主题字体 |
| 电子书正文字体 | 系统默认 | 偏好 → 字体设置 → 电子书字体 |
| 内置选项 | default / serif / sans-serif / monospace | `font_settings_dialog.dart` |
| 自定义字体 | 用户导入 .ttf/.otf | 存在 `fonts/` 目录,`main.dart` 启动时注册 |

---

## 5. 容器与布局(尺寸/圆角/间距)

### 5.1 首页书架(home_page.dart)

| 元素 | 当前值 | 关键词 |
|---|---|---|
| 小/中/大图标网格宽度 | 90 / 140 / 220 | `_gridMaxExtent` |
| 卡片宽高比 | 0.62(高:宽) | `childAspectRatio: 0.62`(两处) |
| 网格间距 | 上下 16 / 左右 12 | `mainAxisSpacing` / `crossAxisSpacing` |
| 卡片圆角 | 8 | `BorderRadius.circular(8)` |
| 书名行字号 | 13 | `fontSize: 13`(卡片) |
| 类型角标字号 | 9 | `_buildTypeBadge` |
| 最近阅读卡宽度 | 72 / 96 / 130 | `_recentCardWidth` |
| 最近阅读栏高度 | 卡宽 × 1.5 + 26 | `_buildRecentSection` 的 `height:` |
| 最近阅读卡字号 | 12 | `fontSize: 12` |
| 已读完角标样式 | 黑 65% 透明、圆角 4 | `_buildFinishedBadge`(两处) |
| 分组标题字号 | 14 加粗 | `_buildGroupedSlivers` |

### 5.2 偏好页(preferences_page.dart)

| 元素 | 当前值 | 关键词 |
|---|---|---|
| 菜单项内边距 | 16 | `EdgeInsets.all(16)` |
| 图标圆底 | 40×40 圆角 20 | `width: 40` |
| 标题字号 | 16 / 14 | `fontSize: 16` |
| 分隔线 | 1px divider 色 | `BorderSide` |

### 5.3 阅读页

| 元素 | 当前值 | 文件 + 关键词 |
|---|---|---|
| EPUB/TXT 正文左右边距 | 20 | `epub_view_page.dart` / `txt_view_page.dart` → `EdgeInsets.fromLTRB(20` |
| 漫画页图片间距 | 8 | `comic_view_page.dart` → `padding` |
| 漫画浮动顶栏高度 | 半高工具栏 | `_buildFloatingTopBar` → `kToolbarHeight / 2` |
| 漫画底栏高度 | 56 + 底部安全区 | `_buildFloatingBottomBar` → `56` |
| PDF 分块 | 见 §7 | `pdf_view_page.dart` |

### 5.4 详情页(book_detail_view.dart)

| 元素 | 当前值 | 关键词 |
|---|---|---|
| 封面卡圆角 | 12 | `BorderRadius.circular(12)` |
| 封面卡宽高比 | 0.75 | `childAspectRatio` |
| 按钮圆角 | 24 | `BorderRadius.circular(24)` |
| 卡片间距 | 16 | `padding` |

---

## 6. 动画与交互

| 动画 | 当前时长 | 文件 + 关键词 |
|---|---|---|
| 漫画顶栏/底栏滑入滑出 | 200ms | `comic_view_page.dart` → `Duration(milliseconds: 200)`(两处) |
| 弹层淡入 | 200ms | 详情页 → `Duration(milliseconds: 200)` |
| 阅读页切换章淡入 | 300ms | `epub_view_page.dart` → `AnimatedSwitcher` |
| 触感反馈 | 长按震动 | `home_page.dart` → `HapticFeedback.mediumImpact()` |

---

## 7. 行为参数(导入/渲染/阅读)

### 7.1 配置项总表(app_config.dart)

> 每个配置项都有默认值。修改默认值直接改 `_xxx = 默认值` 那行;
> 修改用户可调范围去对应设置页找 `min`/`max`。

| 配置项 | 默认值 | 用途 | UI 入口 |
|---|---|---|---|
| `_importMode` | progressive | 导入图片模式(增量/全量) | 设置页 |
| `_importConcurrency` | 2 | 文件导入并发数 | 设置页 |
| `_epubPrefetchChapters` | 8 | EPUB 章节预取数 | 设置页 |
| `_pdfPageMode` | 0 | 0 滑动 / 1 点击翻页 | 阅读偏好 |
| `_pdfOversample` | 1.0 | PDF 清晰度(超采样) | 阅读偏好 |
| `_pdfTileHeight` | 4096 | PDF 分块高度 | 阅读偏好 |
| `_pdfPreviewWidth` | 480 | PDF 预览清晰度 | 阅读偏好 |
| `_pdfRenderConcurrency` | 2 | PDF 并发渲染数 | 阅读偏好 |
| `_swipeChapterSwitch` | true | 滑动切章 | 阅读偏好 |
| `_edgeChapterSwitch` | true | 边缘手势翻章 | 阅读偏好 |
| `_edgeSwipeThreshold` | 0.25 | 边缘触发距离(屏高比例) | 阅读偏好 |
| `_txtSplitByParagraph` | true | TXT 按段落拆章 | TXT 设置 |
| `_txtParagraphsPerChapter` | 60 | 每章段落数 | TXT 设置 |
| `_txtLinesPerChapter` | 300 | 每章行数 | TXT 设置 |
| `_homeSortMode` | 2 | 首页排序方式 | 首页菜单 |
| `_homeGridSize` | 1 | 书架图标大小 | 首页菜单 |
| `_themeMode` | light | 当前主题 | 偏好页 |
| `_themeFontScale` | 1.0 | 全局 UI 字号 | 字体设置 |
| `_themeFontFamily` | null | 主题字体 | 字体设置 |
| `_epubFontFamily` | null | 电子书字体 | 字体设置 |
| `_epubFontSize` | 17.0 | 电子书字号 | 阅读页 |
| `_epubLineHeight` | 1.6 | 行距 | 阅读页 |
| `_epubJustify` | false | 两端对齐 | 阅读页 |
| `_epubLetterSpacing` | 0 | 字母间距 | 阅读页 |

### 7.2 导入行为(zip_importer.dart)

| 行为 | 当前规则 | 关键词 |
|---|---|---|
| 章节排序 | 文件夹名第一个数字优先,相同回退自然排序 | `_firstNumberCompare` |
| 章节名 | 使用包裹图片的文件夹名 | `title: path.basename` |
| 封面识别 | 名为 0 / cover / 封面 的目录 | `'cover'` |
| 支持的图片格式 | jpg/jpeg/png/gif/webp/bmp | `_isImageFile` |
| 解压方式 | Android 用 unzip,Windows 用 PowerShell | `_extractZipWithSystemCommand` |

### 7.3 读完判定(home_page.dart)

| 格式 | 判定 | 关键词 |
|---|---|---|
| 图集 | 最后一章最后一张图 | `_finishedMap` |
| PDF/EPUB | 最后一章且 ≥99% | `entry.image >= 99` |
| TXT | 最后一章且 ≥9900 万分比 | `entry.image >= 9900` |

---

## 8. 文件与存储

### 8.1 运行时文件位置(Android 应用文档目录)

| 文件/目录 | 内容 | 说明 |
|---|---|---|
| `comics.json` | 书架元数据(书名/章节/类型) | 删除即清空书架 |
| `reading_progress.json` | 阅读进度 | 删除即进度归零 |
| `bookmarks/<书名>.json` | 各书书签 | 删除某书签文件即清空该书签 |
| `app_config.json` | 全部配置(§7.1) | 删除即恢复默认 |
| `comics/<书名>/` | 书籍内容(章节文件/封面) | 手动删除 = 卸载该书 |
| `fonts/` | 导入的自定义字体 | 删除后字体选项消失 |

### 8.2 打包配置

| 配置 | 位置 | 说明 |
|---|---|---|
| 仅 arm64 | `android/settings.gradle.kts` | beforeProject 钩子强制 target-platform |
| ABI 排除 | `android/app/build.gradle.kts` | 排除 armeabi-v7a / x86_64 |
| 打包命令 | `BUILD.md` | `flutter build apk --release --obfuscate --split-debug-info=build/symbols` |

---

## 快速定位索引(Ctrl+F 关键词表)

| 想改什么 | 搜索 |
|---|---|
| 任意颜色 | `Color(0x` 或 `Color.fromARGB` |
| 主题色字段 | `scaffoldBackground` 等 |
| 首页标题 | `'鲸阅'` |
| 底部导航 | `label: '首页'` |
| 排序选项文案 | `'最新导入'` |
| 网格大小 | `_gridMaxExtent` |
| 卡片圆角 | `BorderRadius.circular(8)` |
| 类型角标 | `_buildTypeBadge` |
| 已读完角标 | `_buildFinishedBadge` |
| 阅读页边距 | `EdgeInsets.fromLTRB(20` |
| 阅读页字号 | `epubFontSize` |
| 动画时长 | `Duration(milliseconds: 200)` |
| 配置默认值 | `_pdfOversample =` 等 |
| 读完判定 | `_finishedMap` |
| 章节排序 | `_firstNumberCompare` |
