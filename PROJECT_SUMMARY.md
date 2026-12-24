# 鲸阅 - 本地漫画阅读器 项目实现总结

> 一个 Flutter 本地漫画/电子书阅读应用,支持 ZIP 漫画、PDF、EPUB、TXT 四种格式,
> 包含书架管理、阅读进度、书签、主题切换、自定义字体等完整功能。

---

## 目录

1. [项目架构](#1-项目架构)
2. [数据层设计](#2-数据层设计)
3. [导入系统实现](#3-导入系统实现)
4. [四种格式的阅读器实现](#4-四种格式的阅读器实现)
5. [书架与主页](#5-书架与主页)
6. [书签与进度](#6-书签与进度)
7. [主题与偏好设置](#7-主题与偏好设置)
8. [字体系统](#8-字体系统)
9. [易错问题与踩坑记录](#9-易错问题与踩坑记录)
10. [性能优化经验](#10-性能优化经验)

---

## 1. 项目架构

```
lib/
├── main.dart                     # 入口:主题加载、自定义字体注册、PageView 主框架
├── core/
│   ├── models/
│   │   └── comic_model.dart      # Comic / Chapter / ComicImage 数据模型
│   ├── services/
│   │   └── comic_service.dart    # comics.json 读写、阅读进度持久化
│   ├── utils/
│   │   ├── comic_manager.dart    # 全局单例:漫画增删改、导入入口、进度
│   │   ├── app_config.dart       # 全局配置(单例,内存+防抖写盘)
│   │   ├── zip_importer.dart     # ZIP 漫画导入
│   │   ├── pdf_importer.dart     # PDF 导入(单文件/压缩包)
│   │   ├── epub_importer.dart    # EPUB 导入(文本型/漫画型/GBK 兜底)
│   │   ├── txt_importer.dart     # TXT 导入(纯文本,按段落/行拆章)
│   │   ├── bookmark_manager.dart # 书签持久化(每书一个 JSON)
│   │   └── image_dimension_reader.dart # 图片尺寸读取(文件头,不解码整图)
│   └── themes/
│       ├── app_colors.dart       # 6 套主题配色
│       └── theme_controller.dart # 主题切换 + 全局字体缩放
├── presentation/
│   ├── pages/
│   │   ├── home_page.dart        # 首页书架(网格/排序/最近阅读/长按编辑)
│   │   ├── profile_page.dart     # 我的(导入入口/偏好入口)
│   │   ├── preferences_page.dart # 偏好(主题/字体/阅读偏好/TXT 设置)
│   │   ├── reading_preferences_page.dart # 阅读偏好(滑动切章/PDF 设置)
│   │   ├── txt_settings_page.dart       # TXT 拆分设置
│   │   ├── comic_view_page.dart  # 漫画阅读器
│   │   ├── pdf_view_page.dart    # PDF 阅读器(分块渲染)
│   │   ├── epub_view_page.dart   # EPUB 阅读器
│   │   ├── txt_view_page.dart    # TXT 阅读器
│   │   ├── comic_detail_page.dart / epub_detail_page.dart / pdf_detail_page.dart
│   │   └── settings_page.dart    # 设置(导入配置/统计/数据管理)
│   └── widgets/
│       ├── book_detail_view.dart # 详情页公共组件(三页共用)
│       └── font_settings_dialog.dart # 字体设置对话框
```

### 核心设计决策

- **Comic 统一模型**:四种格式都映射为 `Comic(chapters)`,通过 `type` 字段区分
  (`comic` / `pdf` / `epub` / `txt`),书架、详情页、进度系统完全复用
- **单例模式**:`ComicManager`、`AppConfig`、`ThemeController` 均为单例,
  内存列表即最新数据,避免重复读盘
- **JSON 持久化**:`comics.json`(书架)、`reading_progress.json`(进度)、
  `bookmarks/<书名>.json`(书签)、`app_config.json`(配置)

---

## 2. 数据层设计

### Comic 模型

```dart
Comic(name, chapters, originalChapterCount, coverImagePath, type)
- name: 漫画名(同时是目录名、进度/书签的 key)
- chapters: Chapter 列表
- originalChapterCount: 导入时章节数(删除章节后展示不变)
- type: 'comic' / 'pdf' / 'epub' / 'txt'
```

**关键派生属性**:
```dart
bool get isEpub => type == 'epub' || type == 'txt';  // txt 复用电子书能力
bool get isTxt  => type == 'txt';
bool get isPdf  => type == 'pdf';
```

### 存储目录结构

```
应用文档目录/
├── comics.json              # 书架元数据
├── reading_progress.json    # 进度 {书名: {chapter, image, lastReadAt}}
├── app_config.json          # 配置
├── bookmarks/<书名>.json    # 书签
├── fonts/                   # 用户导入的字体
└── comics/<书名>/           # 实际内容
    ├── chapters/            # 章节文件(1.html / 1.pdf / 1.txt / 图片目录)
    ├── source.txt           # TXT 原文(重新拆章用)
    ├── cover.jpg|png        # 封面
    └── images/              # EPUB 提取的图片
```

### 进度格式(易错点)

不同格式的 `image` 字段含义**不同**:
| 格式 | image 字段含义 | 精度 |
|---|---|---|
| 漫画 | 章节内图片索引 | 精确到图 |
| PDF | 滚动百分比 0-100 | 1% |
| EPUB | 滚动百分比 0-100 | 1% |
| TXT | **万分比 0-10000** | 0.01% |

> ⚠️ TXT 曾用"行号",因 ScrollablePositionedList 按估算高度滚动导致
> 超长文本定位偏差大(记 90 行跳到 70 多行),后改为万分比 + 像素 jumpTo。

---

## 3. 导入系统实现

### 导入入口(profile_page)

`FilePicker` 支持 `zip / epub / pdf / txt` 多选,PDF 单独批量,其余并发导入。

### 并发导入(易错点)

```dart
final maxConcurrent = AppConfig().importConcurrency.clamp(1, 4);  // 可配置
Future.wait(List.generate(maxConcurrent, (_) => worker()));
// 全部导入完成后统一串行 saveComic(避免并发写 comics.json)
```

**易错**:并发写同一个 `comics.json` 会竞争,必须导入完成后统一保存。

### ZIP 漫画导入(zip_importer)

1. 系统命令解压(`unzip` / `Expand-Archive`)
2. `_findAllChapterDirs` 递归扫描含图片的目录为章节
3. 章节排序用**自然排序**(`1_1 < 1_2 < 1_10 < 2`),分段数字比较
4. 图片尺寸读取用文件头(`image_dimension_reader`),不解码整图

### PDF 导入(pdf_importer)

- 单个 PDF = 一章;压缩包内全 PDF = 多章连续
- PDF 文件排序用自然排序(修复 `chapter2 < chapter10`)

### EPUB 导入(epub_importer)

**两种类型识别**:
- 文本型:HTML 章节,`_rewriteHtml` 做 CSS 内联、图片路径重写、body 提取
- 漫画型(FXL):`_isComicTypeRef` 检测元数据 + 启发式(前 3 章图片占比),
  提取 `<img>` 为图片章节,`type='comic'`

**GBK 兜底**:UTF-8 解码失败时手动解压 ZIP + fast_gbk 解码(老 EPUB 常见)。

### TXT 导入(txt_importer)

- **不做 HTML 转换**(纯文本直接存 .txt,避免 HtmlWidget 解析开销)
- 自动探测 UTF-8 / GBK
- 按配置拆章:按段落(默认 60 段/章)或按行(默认 300 行/章),偏好可调
- 保留 `source.txt` 原文,支持"重新拆分全部 TXT"

---

## 4. 四种格式的阅读器实现

### 漫画阅读器(comic_view_page)

- `ScrollablePositionedList` 跨章节连续滚动,`ItemPositionsListener` 追踪当前章节
- 图片按显示宽度解码(`ResizeImage`),降低内存
- 章节切换:底栏"上一章/下一章"按钮
- 点击屏幕切换顶栏/底栏显隐(沉浸模式)
- 滑动切换章节(偏好开关):左滑下一章、右滑上一章

### PDF 阅读器(pdf_view_page)——最复杂

**分块渲染(`PdfTiledPageView`)**:

```
超高页面(>20000px)整页渲染会被 GPU 纹理上限降采样 → 模糊
解决:按视口按需渲染
1. 立即渲染低清整页预览(480px 宽,快速显示内容)
2. 监听滚动,用 localToGlobal 计算页面可见区域
3. 只渲染视口内的高清分块(块高 4096px,并发 2 块)
4. 页面级共享缓存(LRU 4 页),滚动回看不重渲染
```

**可调参数(偏好 → 阅读偏好 → PDF 渲染)**:
- 清晰度(超采样倍率 0.8-2.0):渲染像素 = 屏幕像素 × 倍率
- 分块高度(2048/4096/8192)
- 并发渲染数(1-4)
- 预览清晰度(240-960px)

**翻页模式**:滑动连续滚动 / 点击翻页(PageView + 左右半区点击,边缘跨章)

### EPUB 阅读器(epub_view_page)

- `HtmlWidget`(flutter_widget_from_html_core)渲染,`RenderMode.listView` 惰性构建
- 章节缓存 + 预取(`_htmlCache` + `_prefetchChapters`),缓存命中不闪 loading
- `_cleanHtml`:清理标题/段落前导空格
- 阅读设置:字号/行距/两端对齐/字母间距/字体
- 顶栏 4 按钮合并为 ⋮ 菜单(避免挤压标题)
- 横竖屏切换按百分比恢复位置

### TXT 阅读器(txt_view_page)

- `ListView.builder` 惰性渲染(百万行不卡)
- 原生 Text,支持两端对齐、字母间距
- 万分比定位 + 二次校准(与 EPUB 同策略)

### 横竖屏切换处理(易错点)

PDF:方向变化 → 清除旧方向渲染的块和缓存,按新宽度重新渲染
EPUB/TXT:方向变化 → 记录当前百分比,新布局就绪后恢复

---

## 5. 书架与主页

### 首页(home_page)

- **PageView 左右滑动切换首页/我的**
- **网格书架**:小/中/大三档尺寸(90/140/220),组内按名称 ABC 排序
- **排序方式**:最新导入 / 最早导入 / 按类型(漫画→电子书→PDF,组内 ABC)
- **最近阅读栏**:第一栏,按 lastReadAt 倒序最多 4 本,尺寸随网格档位
- 右上角 ⋮ 菜单:排序方式 + 书架图标大小

### 长按编辑

长按 → 弹出菜单:修改名称 / 修改封面 / 删除
- 改名:重命名磁盘目录 + 更新所有章节/图片路径 + 迁移进度 key + 迁移书签文件
- 改封面:file_picker 选图 → 复制为 `cover_<时间戳>.ext`(时间戳文件名
  使图片缓存自动失效,立即生效)

### 详情页公共组件(book_detail_view)

三个详情页(漫画/EPUB/PDF)的封面卡、操作卡、信息卡、书签卡完全重复,
提取为 `BookDetailView`,三页各减约 300 行。

---

## 6. 书签与进度

### 实现

- **自动书签**(最近阅读):每次保存进度时同步更新,每书只保留最新
- **手动书签**:阅读页添加,详情页可跳转/删除
- 存储:`bookmarks/<书名>.json`,按 `isAuto` 区分

### 跳转定位(易错点)

| 格式 | 定位方式 | 易错问题 |
|---|---|---|
| 漫画 | 章节 + 图片索引 | 无 |
| PDF | 百分比 jumpTo | 无(按页) |
| EPUB | 百分比 jumpTo + 300ms 二次校准 | HtmlWidget 异步构建时 maxExtent 未就绪 → 偏差 |
| TXT | 万分比 jumpTo + 250ms 二次校准 | ScrollablePositionedList 估算高度 → 大偏差 |

**二次校准原理**:首次 jumpTo 时内容可能未完全布局,`maxExtent` 是中间值;
延迟后内容稳定,用最终 maxExtent 重新计算百分比位置。

---

## 7. 主题与偏好设置

### 主题(6 套)

| 主题 | 定位 |
|---|---|
| 白色 | 默认 |
| 夜间黑 | 通用深色 |
| 豆沙绿 | 护眼 |
| 淡黄色 | 护眼 |
| 羊皮纸 | Kindle 风格米黄底深棕字 |
| 深蓝夜间 | 低饱和蓝黑 + 浅灰字(避免纯黑纯白高对比) |

### 偏好结构

```
我的 → 偏好
├── 主题颜色
├── 字体设置(主题字体/大小、电子书字体/字号/行距)
├── 阅读偏好
│   ├── 滑动切换章节(左滑上一章/右滑下一章)
│   ├── PDF 翻页模式
│   └── PDF 渲染参数
└── TXT 设置(按段落/按行拆章 + 每章数量 + 重新拆分)
```

### 全局字体大小

`MediaQuery.textScaler` 实现全局 UI 缩放(0.85-1.3),
阅读页正文重置为 `noScaling`(字号由阅读设置单独控制)。

---

## 8. 字体系统

- 内置:系统默认 / serif / sans-serif / monospace
- **自定义字体导入**:file_picker 选 .ttf/.otf → 复制到 `fonts/` 目录 →
  `FontLoader` 注册(以文件路径为 family 标识)→ 出现在字体选项中
- 启动时注册已导入字体(main.dart)
- 电子书字体通过 `fontFamily: 'font_<path>'` 引用

---

## 9. 易错问题与踩坑记录

### 🔴 严重问题

#### 1. PDF 超高页面模糊(20000px+)
- **现象**:高度超过纹理上限的页面整页渲染被降采样 → 模糊
- **原因**:PDFium 原生渲染受 GPU 纹理上限(通常 4096px)限制
- **解决**:分块渲染 → 最终演化为"低清预览 + 视口按需高清块"
- **教训**:pdfrx 的 `page.render` 支持子区域渲染
  (`x/y/width/height` + `fullWidth/fullHeight`),这是分块的基础

#### 2. PDF 阅读跳动/突然跳位
- **原因**:PdfTiledPageView 首帧 `_pagePointSize == null` → 高度 0,
  内容加载后突变为全高 → ListView 布局突变 → 滚动位置瞬间偏移
- **解决**:initState/didUpdateWidget 立即设置点尺寸(来自 document,
  无需 MediaQuery),首帧就有正确高度
- **教训**:ListView 的 item 高度必须首帧确定,否则必跳

#### 3. 封面修改后不生效(需重启)
- **原因**:`Image.file` 用 FileImage 缓存,key = 路径,
  文件内容变了但路径没变 → 缓存不失效
- **解决**:封面文件名带时间戳(`cover_<ms>.ext`),路径变化自动绕过缓存
- **教训**:Flutter 图片缓存 key 是路径,改内容必须改路径或 evict

#### 4. 滑块"非常不灵敏"
- **根因 A**:滑块 onChanged 每次 `await _save()` → `writeAsStringSync`
  同步写盘阻塞 UI → 每秒几十次同步 IO
- **根因 B**:滑块 value 读配置,而配置更新被防抖延迟 →
  滑块被拉回原位(表现为不灵敏)
- **根因 C**:主题字体大小滑块拖动时 `refresh()` 重建整个 MaterialApp
- **解决**:异步写盘 + 防抖合并写盘 + onChanged 立即更新内存
  (只延迟正文重建)+ 松手(onChangeEnd)才刷新全局

#### 5. 阅读页返回跳到主页(跳过详情页)
- **原因**:PopScope 回调里无条件 `Navigator.pop()`,
  程序化 pop 后回调会以 didPop=true 再次触发 → 连续 pop 两次
- **解决**:`if (didPop) return;` + `canPop()` 检查
- **教训**:`onPopInvokedWithResult` 的 didPop 参数必须处理

#### 6. 详情页返回后自动书签不显示
- **原因**:"继续阅读"入口 `_openReader` 的 push 没有
  `.then((_) => _loadBookmarks())` 刷新书签(书签入口有)
- **解决**:两个入口统一加 then 刷新

#### 7. TXT 定位不准(记 90 行跳 70 多行)
- **原因**:ScrollablePositionedList 的 scrollTo 在目标 item 未构建时
  按"默认高度估算"滚动,超长列表累计偏差大
- **解决**:放弃行号,改**万分比 + 像素 jumpTo + 二次校准**
- **教训**:基于索引的滚动定位在非固定高度列表上不可靠,
  基于像素的百分比定位更稳

#### 8. 编码损坏事故(PowerShell 写文件)
- **现象**:用 PowerShell `Set-Content` 写 .dart 文件,
  中文注释全部乱码、换行丢失导致注释吞代码、重复类定义
- **原因**:PowerShell 5.1 默认按系统编码(GBK)处理,UTF-8 文件被二次编码
- **解决**:用 Dart 脚本按行号修复,逐个删除重复/损坏片段
- **教训**:**不要用 PowerShell 直接写含中文的代码文件**,
  用 edit/write 工具或 Dart 脚本

### 🟡 中等问题

#### 9. EPUB 切章卡顿
- **原因**:HtmlWidget 的 rebuildTriggers 含 html,切章必须全量重建
  widget 树;缓存命中仍闪 loading;预取未完成返回空字符串白屏
- **解决**:缓存命中不闪 loading + 保留旧内容 + 轮询等待预取 +
  兜底标题 + `RenderMode.listView` 惰性构建 + AnimatedSwitcher 淡入

#### 10. 漫画无法滑动(点击层拦截)
- **原因**:全屏 `Positioned.fill` 点击层用 `HitTestBehavior.opaque`
  拦截了下层列表的滚动手势
- **解决**:改 `translucent`(不拦截下层手势,只处理自己区域)

#### 11. 漫画底栏按钮点击不了
- **原因**:点击层在 Stack 最上层(在按钮之上),按钮收不到事件
- **解决**:点击层移到顶栏/底栏之下,Stack 上层优先命中

#### 12. 横竖屏切换位置偏移
- PDF:渲染尺寸依赖屏幕宽度,方向变化后必须清缓存重渲染
- EPUB/TXT:像素偏移在布局重排后失效,记录百分比恢复

#### 13. PDF 滚动卡顿
- **原因**:原实现滚动时页面滚出视口即销毁,滚回重新渲染整页
  (无缓存、串行逐块)
- **解决**:方向预取(视口前方 3 块)+ 并发渲染(可配)+
  停止滚动 500ms 后全量填充 + 页面级 LRU 缓存

#### 14. EPUB 标题多余空格
- **解决**:`_cleanHtml` 正则清理 h1-h6 内和 p 标签前导空白

#### 15. 导入并发写盘竞争
- **解决**:并发解压导入,完成后统一串行保存 comics.json

#### 16. 章节排序错误(1_10 < 1_2)
- **解决**:自然排序(分段数字比较),应用于 ZIP 章节目录、图片、PDF 文件

---

## 10. 性能优化经验

### 图片/渲染
- 图片按显示宽度解码(`ResizeImage`),大图内存降低数倍
- 图片尺寸用文件头读取,不解码整图(导入速度)
- PDF 视口按需渲染 + 共享缓存(LRU 4 页)
- 分块渲染:单块 ≤4096px 满足 GPU 纹理上限

### 列表
- 漫画/PDF/TXT 均用 builder 惰性构建 + cacheExtent
- HtmlWidget 用 `RenderMode.listView` 只构建可见节点
- 单块 `RepaintBoundary` 隔离重绘

### 存储
- `ComicManager` 内存缓存,首次加载后不重复读盘
- 进度 800ms 防抖保存;配置 300ms 防抖合并写盘
- 章节 HTML 缓存 + 预取相邻章节

### UI
- 顶栏/底栏用 ValueNotifier 隔离,切换时不重建正文
- 滑块拖动只更新内存,正文重建防抖
- 详情页公共组件复用,消除三页重复(减 899 行)

---

## 附录:打包与发布

```bash
# 默认打包(已固化 arm64,见 android/settings.gradle.kts 的 beforeProject 钩子)
flutter build apk --release

# 推荐:混淆 + 符号表
flutter build apk --release --obfuscate --split-debug-info=build/symbols
```

**关键配置**(详见 BUILD.md):
- `android/settings.gradle.kts`:beforeProject 强制 target-platform=android-arm64
  (flutter 命令行 -P 优先级高于 gradle.properties,必须用钩子)
- `android/app/build.gradle.kts`:abiFilters + packaging 排除多余 ABI
  (pdfium_dart 的 native assets hook 不走 abiFilters)
- 体积优化:37.8MB → 26.2MB(排除 armeabi-v7a/x86_64 的 PDFium 约 10MB)
- Windows 上 AOT 编译 android-arm 会崩溃(0xC0000005),
  全量构建失败是环境问题,arm64 单架构正常
