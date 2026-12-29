import 'dart:async';
import 'package:flutter/foundation.dart';
import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../themes/app_colors.dart';

enum ImportMode { progressive, allAtOnce }

/// 触感震动样式（系统默认 / 不同节奏与力度）
enum AppVibrationStyle { system, light, crisp, soft, strong, doubleTap }

extension AppVibrationStyleInfo on AppVibrationStyle {
  String get label => switch (this) {
    AppVibrationStyle.system => '系统默认',
    AppVibrationStyle.light => '轻点',
    AppVibrationStyle.crisp => '清脆',
    AppVibrationStyle.soft => '柔和',
    AppVibrationStyle.strong => '强脉冲',
    AppVibrationStyle.doubleTap => '双震',
  };

  String get description => switch (this) {
    AppVibrationStyle.system => '跟随手机系统默认触感',
    AppVibrationStyle.light => '短促轻微的一下',
    AppVibrationStyle.crisp => '两次干净利落的轻震',
    AppVibrationStyle.soft => '稍长但轻柔的触感',
    AppVibrationStyle.strong => '单次有力的强脉冲',
    AppVibrationStyle.doubleTap => '间隔明显的两下震动',
  };
}

class AppConfig {
  static final AppConfig _instance = AppConfig._internal();
  factory AppConfig() => _instance;
  AppConfig._internal();

  ImportMode _importMode = ImportMode.progressive;
  ImportMode get importMode => _importMode;

  /// 当前主题模式，默认白色（日间）
  AppThemeMode _themeMode = AppThemeMode.light;
  AppThemeMode get themeMode => _themeMode;

  /// 点击震动反馈开关（按钮/切换/切章等，默认关闭）
  bool _clickHapticsEnabled = false;
  bool get clickHapticsEnabled => _clickHapticsEnabled;
  Future<void> setClickHapticsEnabled(bool value) async {
    _clickHapticsEnabled = value;
    await saveNow();
  }

  /// 震动样式（默认跟随系统；其他样式使用原生自定义波形）
  AppVibrationStyle _vibrationStyle = AppVibrationStyle.system;
  AppVibrationStyle get vibrationStyle => _vibrationStyle;
  Future<void> setVibrationStyle(AppVibrationStyle value) async {
    _vibrationStyle = value;
    await saveNow();
  }

  /// 自定义震动样式强度（1~5，默认 3）
  int _vibrationStrength = 3;
  int get vibrationStrength => _vibrationStrength;
  Future<void> setVibrationStrength(int value) async {
    _vibrationStrength = value.clamp(1, 5);
    await saveNow();
  }

  /// 下载线程数（同时下载图片数，1~4，默认双线程）
  int _downloadThreads = 2;
  int get downloadThreads => _downloadThreads;
  Future<void> setDownloadThreads(int value) async {
    _downloadThreads = value.clamp(1, 4);
    await saveNow();
  }

  /// 单本漫画同时下载的章节数（1~4，默认 2）
  int _downloadChapterConcurrency = 2;
  int get downloadChapterConcurrency => _downloadChapterConcurrency;
  Future<void> setDownloadChapterConcurrency(int value) async {
    _downloadChapterConcurrency = value.clamp(1, 4);
    await saveNow();
  }

  /// 跳过失败章节继续下载新章节（默认开启）；仍可手动单章重试或一键重试
  bool _skipFailedChapters = true;
  bool get skipFailedChapters => _skipFailedChapters;
  Future<void> setSkipFailedChapters(bool value) async {
    _skipFailedChapters = value;
    await saveNow();
  }

  /// 自定义漫画下载目录；为空表示使用默认的 `<应用数据目录>/comics`
  String? _downloadPath;
  String? get downloadPath => _downloadPath;
  Future<void> setDownloadPath(String? path) async {
    final trimmed = path?.trim() ?? '';
    _downloadPath = trimmed.isEmpty ? null : trimmed;
    await saveNow();
  }

  /// 清除全部数据时恢复所有设置为默认值（不立即写回配置文件）
  void resetToDefaultsInMemory() {
    _saveDebounce?.cancel();
    _saveDebounce = null;
    _importMode = ImportMode.progressive;
    _themeMode = AppThemeMode.light;
    _clickHapticsEnabled = false;
    _vibrationStyle = AppVibrationStyle.system;
    _vibrationStrength = 3;
    _downloadThreads = 2;
    _downloadChapterConcurrency = 2;
    _skipFailedChapters = true;
    _downloadPath = null;
    _epubFontSize = 17.0;
    _epubLineHeight = 1.6;
    _epubJustify = false;
    _readerBackground = 'theme';
    _epubLetterSpacing = 0;
    _homeSortMode = 0;
    _homeDefaultOrderCustom = false;
    _epubPrefetchChapters = 8;
    _homeGridSize = 1;
    _comicReadingMode = 0;
    _comicDecodeQuality = 0;
    _comicFilterQuality = 0;
    _comicBrightness = 0.0;
    _comicContrast = 1.0;
    _comicSaturation = 1.0;
    _comicGrayscale = false;
    _comicInvert = false;
    _pdfPageMode = 0;
    _pdfOversample = 1.0;
    _pdfTileHeight = 4096;
    _pdfPreviewWidth = 480;
    _pdfRenderConcurrency = 2;
    _importConcurrency = 2;
    _importThreads = 2;
    _swipeChapterSwitch = true;
    _swipeChapterVelocity = 200;
    _pageSwitchResistance = 0.15;
    _scrollSpeedRatio = 1.0;
    _scrollFlingMultiplier = 0.85;
    _scrollFriction = 0.020;
    _scrollPhysicsTuned = true;
    _txtSplitByParagraph = true;
    _txtParagraphsPerChapter = 60;
    _txtLinesPerChapter = 300;
    _edgeChapterSwitch = true;
    _edgeSwipeThreshold = 0.25;
    _themeFontFamily = null;
    _themeFontScale = 1.0;
    _epubFontFamily = null;
    _importedFonts = [];
  }

  /// 电子书阅读字号（默认 17）
  double _epubFontSize = 17.0;
  double get epubFontSize => _epubFontSize;

  /// 电子书阅读行距倍数（默认 1.6）
  double _epubLineHeight = 1.6;
  double get epubLineHeight => _epubLineHeight;

  /// 电子书正文两端对齐（英文每行尾部参差不齐时开启）
  bool _epubJustify = false;
  bool get epubJustify => _epubJustify;

  /// 阅读背景色：'theme' = 跟随主题；否则为 '背景HEX|文字HEX'
  String _readerBackground = 'theme';
  String get readerBackground => _readerBackground;
  Future<void> setReaderBackground(String value) async {
    _readerBackground = value;
    await saveNow();
  }

  /// 电子书正文字母间距（0 = 默认，英文排版可微调）
  double _epubLetterSpacing = 0;
  double get epubLetterSpacing => _epubLetterSpacing;

  /// 首页排序方式：0=默认排序(按导入顺序，可手动拖拽调整) 1=按类型 2=文件夹分类 3=书架分类
  int _homeSortMode = 0;
  int get homeSortMode => _homeSortMode;

  /// EPUB 章节预存数量（预加载章节 HTML，0=不预存，-1=全部预存）
  int _epubPrefetchChapters = 8;
  int get epubPrefetchChapters => _epubPrefetchChapters;

  /// 首页书架图标大小：0=小 1=中 2=大（默认中）
  int _homeGridSize = 1;
  int get homeGridSize => _homeGridSize;

  /// 漫画阅读模式：0=竖向连续滚动 1=横向翻页（左翻/从左往右） 2=横向翻页（右翻/从右往左）
  int _comicReadingMode = 0;
  int get comicReadingMode => _comicReadingMode;
  Future<void> setComicReadingMode(int v) async {
    _comicReadingMode = v.clamp(0, 2);
    await saveNow();
  }

  /// 漫画解码清晰度：0=标准(1.0x) 1=高清(1.5x) 2=超清(2.0x)
  int _comicDecodeQuality = 0;
  int get comicDecodeQuality => _comicDecodeQuality;
  Future<void> setComicDecodeQuality(int v) async {
    _comicDecodeQuality = v.clamp(0, 2);
    await saveNow();
  }

  /// 漫画图片缩放滤镜质量：0=medium 1=high
  int _comicFilterQuality = 0;
  int get comicFilterQuality => _comicFilterQuality;
  Future<void> setComicFilterQuality(int v) async {
    _comicFilterQuality = v.clamp(0, 1);
    await saveNow();
  }

  /// 漫画图片亮度偏移（-0.5 ~ 0.5，0 = 原始）
  double _comicBrightness = 0.0;
  double get comicBrightness => _comicBrightness;
  Future<void> setComicBrightness(double v) async {
    _comicBrightness = _finiteOr(v, 0.0).clamp(-0.5, 0.5);
    saveDebounced();
  }

  /// 漫画图片对比度倍数（0.5 ~ 1.5，1 = 原始）
  double _comicContrast = 1.0;
  double get comicContrast => _comicContrast;
  Future<void> setComicContrast(double v) async {
    _comicContrast = _finiteOr(v, 1.0).clamp(0.5, 1.5);
    saveDebounced();
  }

  /// 漫画图片饱和度倍数（0.0 ~ 2.0，1 = 原始）
  double _comicSaturation = 1.0;
  double get comicSaturation => _comicSaturation;
  Future<void> setComicSaturation(double v) async {
    _comicSaturation = _finiteOr(v, 1.0).clamp(0.0, 2.0);
    saveDebounced();
  }

  /// 漫画图片黑白（灰度）
  bool _comicGrayscale = false;
  bool get comicGrayscale => _comicGrayscale;
  Future<void> setComicGrayscale(bool v) async {
    _comicGrayscale = v;
    await saveNow();
  }

  /// 漫画图片反色（负片/夜间）
  bool _comicInvert = false;
  bool get comicInvert => _comicInvert;
  Future<void> setComicInvert(bool v) async {
    _comicInvert = v;
    await saveNow();
  }

  /// 重置漫画增强参数（保留解码清晰度与滤镜质量）
  Future<void> resetComicEnhancements() async {
    _comicBrightness = 0.0;
    _comicContrast = 1.0;
    _comicSaturation = 1.0;
    _comicGrayscale = false;
    _comicInvert = false;
    await saveNow();
  }

  /// PDF 翻页模式：0=滑动连续滚动 1=点击翻页（保留上一章/下一章按钮）
  int _pdfPageMode = 0;
  int get pdfPageMode => _pdfPageMode;

  /// PDF 渲染超采样倍率：渲染像素 / 屏幕物理像素（1.0 = 1:1 清晰）
  double _pdfOversample = 1.0;
  double get pdfOversample => _pdfOversample;

  /// PDF 分块渲染单块最大高度（像素），仅影响超长页面（>块高才分块）
  int _pdfTileHeight = 4096;
  int get pdfTileHeight => _pdfTileHeight;

  /// PDF 低清预览渲染宽度（像素），滚动时先快速显示的内容
  double _pdfPreviewWidth = 480;
  double get pdfPreviewWidth => _pdfPreviewWidth;

  /// PDF 分块渲染并发数（同时渲染几块，1-4，默认 2）
  int _pdfRenderConcurrency = 2;
  int get pdfRenderConcurrency => _pdfRenderConcurrency;

  /// 文件导入并发数（同时导入几个文件，1-4，默认 2）
  int _importConcurrency = 2;
  int get importConcurrency => _importConcurrency;

  /// 导入线程数（1~8，默认 2；控制并发导入的文件数）
  int _importThreads = 2;
  int get importThreads => _importThreads;
  Future<void> setImportThreads(int v) async {
    _importThreads = v.clamp(1, 8);
    await saveNow();
  }

  /// 阅读切换模式：屏幕内左滑上一章、右滑下一章（所有有章节的格式适用）
  bool _swipeChapterSwitch = true;
  bool get swipeChapterSwitch => _swipeChapterSwitch;

  /// 阅读器左右滑切章距离阈值（px，默认 200；一次滑动累计距离达标才切章）
  double _swipeChapterVelocity = 200;
  double get swipeChapterVelocity => _swipeChapterVelocity;
  Future<void> setSwipeChapterVelocity(double v) async {
    _swipeChapterVelocity = v;
    await saveNow();
  }

  /// 导航页左右切换阻力系数（0.2~1.0，默认 0.45；越小滑动越费力）
  double _pageSwitchResistance = 0.15;
  double get pageSwitchResistance => _pageSwitchResistance;
  Future<void> setPageSwitchResistance(double v) async {
    _pageSwitchResistance = v;
    await saveNow();
  }

  /// 阅读器滚动速度（手指位移→内容位移倍率，0.1~2.0，默认 1.0；越小阻力越大）
  double _scrollSpeedRatio = 1.0;
  double get scrollSpeedRatio => _scrollSpeedRatio;
  Future<void> setScrollSpeedRatio(double v) async {
    _scrollSpeedRatio = v;
    await saveNow();
  }

  /// 阅读器松手惯性滑行强度（0.5~1.5，默认 0.85；越小松手后越快停住）
  double _scrollFlingMultiplier = 0.85;
  double get scrollFlingMultiplier => _scrollFlingMultiplier;
  Future<void> setScrollFlingMultiplier(double v) async {
    _scrollFlingMultiplier = v.clamp(0.5, 1.5).toDouble();
    await saveNow();
  }

  /// 阅读器滚动摩擦系数（0.012~0.035，默认 0.020；越大滑行停止越快）
  double _scrollFriction = 0.020;
  double get scrollFriction => _scrollFriction;
  Future<void> setScrollFriction(double v) async {
    _scrollFriction = v.clamp(0.012, 0.035).toDouble();
    await saveNow();
  }

  /// 新版阅读惯性默认参数是否已应用（用于迁移旧配置里的过长滑行参数）
  bool _scrollPhysicsTuned = true;

  /// TXT 拆分方式：true=按段落拆章，false=按行拆章
  bool _txtSplitByParagraph = true;
  bool get txtSplitByParagraph => _txtSplitByParagraph;

  /// TXT 每章段落数（按段落拆章时生效）
  int _txtParagraphsPerChapter = 60;
  int get txtParagraphsPerChapter => _txtParagraphsPerChapter;

  /// TXT 每章行数（按行拆章时生效）
  int _txtLinesPerChapter = 300;
  int get txtLinesPerChapter => _txtLinesPerChapter;

  /// 边缘手势翻章：章节末尾下拉超过阈值切下一章、开头下拉超过阈值切上一章
  bool _edgeChapterSwitch = true;
  bool get edgeChapterSwitch => _edgeChapterSwitch;

  /// 边缘手势翻章触发距离：占屏幕高度的比例（默认 1/4，可调 0.1-0.6）
  double _edgeSwipeThreshold = 0.25;
  double get edgeSwipeThreshold => _edgeSwipeThreshold;

  /// 主题字体族（null = 跟随系统默认）
  String? _themeFontFamily;
  String? get themeFontFamily => _themeFontFamily;

  /// 主题字体大小缩放比例（全局 UI 文字，1.0 = 默认）
  double _themeFontScale = 1.0;
  double get themeFontScale => _themeFontScale;

  /// 电子书正文字体族（null = 跟随系统默认）
  String? _epubFontFamily;
  String? get epubFontFamily => _epubFontFamily;

  /// 自定义导入的字体列表（文件绝对路径）
  List<String> _importedFonts = [];
  List<String> get importedFonts => List.unmodifiable(_importedFonts);

  /// 迁移旧版排序索引（新旧枚举一致，仅兼容早期数据）
  ///
  /// 枚举：0=默认排序 1=按文件类型 2=文件夹分类 3=书架分类
  static int _migrateSortMode(int old) {
    return old.clamp(0, 3);
  }

  /// 读取整数配置并限制范围，类型非法时回退默认值
  static int _readIntInRange(dynamic value, int fallback, int min, int max) {
    if (value is num) {
      return value.toInt().clamp(min, max);
    }
    return fallback;
  }

  /// 读取浮点配置并限制范围，类型非法/非有限数时回退默认值
  static double _readDoubleInRange(
    dynamic value,
    double fallback,
    double min,
    double max,
  ) {
    if (value is num) {
      final v = value.toDouble();
      if (v.isNaN || v.isInfinite) return fallback;
      return v.clamp(min, max);
    }
    return fallback;
  }

  /// 规范化 setter 传入的浮点数，非有限数回退默认值
  static double _finiteOr(double value, double fallback) {
    return value.isNaN || value.isInfinite ? fallback : value;
  }

  Future<void> load() async {
    try {
      final file = await _getConfigFile();
      if (file.existsSync()) {
        final content = file.readAsStringSync();
        final json = jsonDecode(content);
        _importMode = ImportMode.values[json['importMode'] ?? 0];
        // 兼容旧配置：未保存过主题时默认 light
        final themeIndex = json['themeMode'] ?? AppThemeMode.light.index;
        _themeMode = AppThemeMode
            .values[themeIndex.clamp(0, AppThemeMode.values.length - 1)];
        // 新版本默认关闭点击震动；仅当用户在新版中显式设置过才沿用其选择
        final hapticsDefaultOffApplied =
            json['hapticsDefaultOffVersion'] == 1;
        _clickHapticsEnabled =
            hapticsDefaultOffApplied && json['clickHapticsEnabled'] is bool
            ? json['clickHapticsEnabled'] as bool
            : false;
        final vibrationStyleRaw = json['vibrationStyle'];
        if (vibrationStyleRaw is num) {
          final index = vibrationStyleRaw.toInt();
          _vibrationStyle = index >= 0 && index < AppVibrationStyle.values.length
              ? AppVibrationStyle.values[index]
              : AppVibrationStyle.system;
        } else if (vibrationStyleRaw is String) {
          _vibrationStyle = AppVibrationStyle.values.firstWhere(
            (e) => e.name == vibrationStyleRaw,
            orElse: () => AppVibrationStyle.system,
          );
        } else {
          _vibrationStyle = AppVibrationStyle.system;
        }
        _vibrationStrength = _readIntInRange(
          json['vibrationStrength'],
          3,
          1,
          5,
        );
        _downloadThreads = _readIntInRange(
          json['downloadThreads'],
          2,
          1,
          4,
        );
        _downloadChapterConcurrency = _readIntInRange(
          json['downloadChapterConcurrency'],
          2,
          1,
          4,
        );
        _skipFailedChapters = json['skipFailedChapters'] is bool
            ? json['skipFailedChapters'] as bool
            : true;
        final rawDownloadPath = json['downloadPath']?.toString().trim() ?? '';
        _downloadPath = rawDownloadPath.isEmpty ? null : rawDownloadPath;
        _epubFontSize = (json['epubFontSize'] as num?)?.toDouble() ?? 17.0;
        _epubLineHeight = (json['epubLineHeight'] as num?)?.toDouble() ?? 1.6;
        _epubJustify = json['epubJustify'] ?? false;
        _readerBackground = json['readerBackground'] as String? ?? 'theme';
        _epubLetterSpacing =
            (json['epubLetterSpacing'] as num?)?.toDouble() ?? 0;
        _homeSortMode = _migrateSortMode(
          (json['homeSortMode'] as num?)?.toInt() ?? 0,
        );
        _homeDefaultOrderCustom =
            json['homeDefaultOrderCustom'] as bool? ?? false;
        _epubPrefetchChapters =
            (json['epubPrefetchChapters'] as num?)?.toInt() ?? 8;
        _homeGridSize = (json['homeGridSize'] as num?)?.toInt() ?? 1;
        final rawComicReadingMode = json['comicReadingMode'];
        _comicReadingMode =
            rawComicReadingMode is int &&
                rawComicReadingMode >= 0 &&
                rawComicReadingMode <= 2
            ? rawComicReadingMode
            : 0;
        _comicDecodeQuality = _readIntInRange(
          json['comicDecodeQuality'],
          0,
          0,
          2,
        );
        _comicFilterQuality = _readIntInRange(
          json['comicFilterQuality'],
          0,
          0,
          1,
        );
        _comicBrightness = _readDoubleInRange(
          json['comicBrightness'],
          0.0,
          -0.5,
          0.5,
        );
        _comicContrast = _readDoubleInRange(
          json['comicContrast'],
          1.0,
          0.5,
          1.5,
        );
        _comicSaturation = _readDoubleInRange(
          json['comicSaturation'],
          1.0,
          0.0,
          2.0,
        );
        _comicGrayscale = json['comicGrayscale'] is bool
            ? json['comicGrayscale'] as bool
            : false;
        _comicInvert = json['comicInvert'] is bool
            ? json['comicInvert'] as bool
            : false;
        _pdfPageMode = (json['pdfPageMode'] as num?)?.toInt() ?? 0;
        _pdfOversample = (json['pdfOversample'] as num?)?.toDouble() ?? 1.0;
        _pdfTileHeight = (json['pdfTileHeight'] as num?)?.toInt() ?? 4096;
        _pdfPreviewWidth = (json['pdfPreviewWidth'] as num?)?.toDouble() ?? 480;
        _pdfRenderConcurrency =
            (json['pdfRenderConcurrency'] as num?)?.toInt() ?? 2;
        _importConcurrency = (json['importConcurrency'] as num?)?.toInt() ?? 2;
        _importThreads = (json['importThreads'] as int?) ?? _importConcurrency;
        _swipeChapterSwitch = json['swipeChapterSwitch'] ?? true;
        _swipeChapterVelocity =
            (json['swipeChapterVelocity'] as num?)?.toDouble() ?? 200;
        _pageSwitchResistance =
            (json['pageSwitchResistance'] as num?)?.toDouble() ?? 0.15;
        final rawFling = (json['scrollFlingMultiplier'] as num?)?.toDouble();
        final rawFriction = (json['scrollFriction'] as num?)?.toDouble();
        _scrollSpeedRatio =
            (json['scrollSpeedRatio'] as num?)?.toDouble() ?? 1.0;
        _scrollPhysicsTuned = json['scrollPhysicsTuned'] == true;
        if (!_scrollPhysicsTuned) {
          // 旧版本默认（1.2x 惯性 + 0.012 摩擦）滑行距离过长；
          // 仅当用户仍在使用旧默认值时迁移到新的跟手配置，自定义值保留。
          _scrollFlingMultiplier =
              (rawFling == null || rawFling == 1.2) ? 0.85 : rawFling;
          _scrollFriction =
              (rawFriction == null || rawFriction == 0.012) ? 0.020 : rawFriction;
          _scrollPhysicsTuned = true;
        } else {
          _scrollFlingMultiplier = rawFling ?? 0.85;
          _scrollFriction = rawFriction ?? 0.020;
        }
        _scrollFlingMultiplier = _scrollFlingMultiplier.clamp(0.5, 1.5).toDouble();
        _scrollFriction = _scrollFriction.clamp(0.012, 0.035).toDouble();
        _txtSplitByParagraph = json['txtSplitByParagraph'] ?? true;
        _txtParagraphsPerChapter =
            (json['txtParagraphsPerChapter'] as num?)?.toInt() ?? 60;
        _txtLinesPerChapter =
            (json['txtLinesPerChapter'] as num?)?.toInt() ?? 300;
        _edgeChapterSwitch = json['edgeChapterSwitch'] ?? true;
        _edgeSwipeThreshold =
            (json['edgeSwipeThreshold'] as num?)?.toDouble() ?? 0.15;
        _themeFontFamily = json['themeFontFamily'] as String?;
        _themeFontScale = (json['themeFontScale'] as num?)?.toDouble() ?? 1.0;
        _epubFontFamily = json['epubFontFamily'] as String?;
        _importedFonts = (json['importedFonts'] as List?)?.cast<String>() ?? [];
      }
    } catch (e) {
      debugPrint('加载配置失败: $e');
    }
  }

  Future<void> setImportMode(ImportMode mode) async {
    _importMode = mode;
    await saveNow();
  }

  Future<void> setThemeMode(AppThemeMode mode) async {
    _themeMode = mode;
    await saveNow();
  }

  Future<void> setEpubFontSize(double size) async {
    _epubFontSize = size;
    saveDebounced();
  }

  Future<void> setEpubLineHeight(double height) async {
    _epubLineHeight = height;
    saveDebounced();
  }

  Future<void> setEpubJustify(bool enabled) async {
    _epubJustify = enabled;
    await saveNow();
  }

  Future<void> setEpubLetterSpacing(double spacing) async {
    _epubLetterSpacing = spacing;
    saveDebounced();
  }

  Future<void> setHomeSortMode(int mode) async {
    _homeSortMode = mode;
    await saveNow();
  }

  /// 默认排序是否已被用户手动拖拽调整过（true 时按 comics 数组顺序展示）
  bool _homeDefaultOrderCustom = false;
  bool get homeDefaultOrderCustom => _homeDefaultOrderCustom;

  Future<void> setHomeDefaultOrderCustom(bool value) async {
    _homeDefaultOrderCustom = value;
    await saveNow();
  }

  Future<void> setEpubPrefetchChapters(int count) async {
    _epubPrefetchChapters = count;
    await saveNow();
  }

  Future<void> setHomeGridSize(int size) async {
    _homeGridSize = size;
    await saveNow();
  }

  Future<void> setPdfPageMode(int mode) async {
    _pdfPageMode = mode;
    await saveNow();
  }

  Future<void> setPdfOversample(double value) async {
    _pdfOversample = value;
    saveDebounced();
  }

  Future<void> setPdfTileHeight(int value) async {
    _pdfTileHeight = value;
    await saveNow();
  }

  Future<void> setPdfPreviewWidth(double value) async {
    _pdfPreviewWidth = value;
    saveDebounced();
  }

  Future<void> setPdfRenderConcurrency(int value) async {
    _pdfRenderConcurrency = value;
    await saveNow();
  }

  Future<void> setImportConcurrency(int value) async {
    _importConcurrency = value;
    await saveNow();
  }

  Future<void> setSwipeChapterSwitch(bool enabled) async {
    _swipeChapterSwitch = enabled;
    await saveNow();
  }

  Future<void> setTxtSplitByParagraph(bool value) async {
    _txtSplitByParagraph = value;
    await saveNow();
  }

  Future<void> setTxtParagraphsPerChapter(int value) async {
    _txtParagraphsPerChapter = value;
    saveDebounced();
  }

  Future<void> setTxtLinesPerChapter(int value) async {
    _txtLinesPerChapter = value;
    saveDebounced();
  }

  Future<void> setEdgeChapterSwitch(bool enabled) async {
    _edgeChapterSwitch = enabled;
    await saveNow();
  }

  Future<void> setEdgeSwipeThreshold(double ratio) async {
    _edgeSwipeThreshold = ratio;
    await saveNow();
  }

  Future<void> setThemeFontFamily(String? family) async {
    _themeFontFamily = family;
    await saveNow();
  }

  Future<void> setThemeFontScale(double scale) async {
    _themeFontScale = scale;
    saveDebounced();
  }

  Future<void> setEpubFontFamily(String? family) async {
    _epubFontFamily = family;
    await saveNow();
  }

  /// 添加导入的字体文件路径（去重）
  Future<void> addImportedFont(String path) async {
    if (!_importedFonts.contains(path)) {
      _importedFonts.add(path);
      await _save();
    }
  }

  /// 移除导入的字体文件路径
  Future<void> removeImportedFont(String path) async {
    _importedFonts.remove(path);
    await _save();
  }

  Future<void> _save() async {
    try {
      final file = await _getConfigFile();
      final json = {
        'importMode': _importMode.index,
        'themeMode': _themeMode.index,
        'clickHapticsEnabled': _clickHapticsEnabled,
        'hapticsDefaultOffVersion': 1,
        'vibrationStyle': _vibrationStyle.name,
        'vibrationStrength': _vibrationStrength,
        'downloadThreads': _downloadThreads,
        'downloadChapterConcurrency': _downloadChapterConcurrency,
        'skipFailedChapters': _skipFailedChapters,
        if (_downloadPath != null) 'downloadPath': _downloadPath,
        'epubFontSize': _epubFontSize,
        'epubLineHeight': _epubLineHeight,
        'epubJustify': _epubJustify,
        'readerBackground': _readerBackground,
        'epubLetterSpacing': _epubLetterSpacing,
        'homeSortMode': _homeSortMode,
        'homeDefaultOrderCustom': _homeDefaultOrderCustom,
        'epubPrefetchChapters': _epubPrefetchChapters,
        'homeGridSize': _homeGridSize,
        'comicReadingMode': _comicReadingMode,
        'comicDecodeQuality': _comicDecodeQuality,
        'comicFilterQuality': _comicFilterQuality,
        'comicBrightness': _comicBrightness,
        'comicContrast': _comicContrast,
        'comicSaturation': _comicSaturation,
        'comicGrayscale': _comicGrayscale,
        'comicInvert': _comicInvert,
        'pdfPageMode': _pdfPageMode,
        'pdfOversample': _pdfOversample,
        'pdfTileHeight': _pdfTileHeight,
        'pdfPreviewWidth': _pdfPreviewWidth,
        'pdfRenderConcurrency': _pdfRenderConcurrency,
        'importConcurrency': _importConcurrency,
        'importThreads': _importThreads,
        'swipeChapterSwitch': _swipeChapterSwitch,
        'swipeChapterVelocity': _swipeChapterVelocity,
        'pageSwitchResistance': _pageSwitchResistance,
        'scrollSpeedRatio': _scrollSpeedRatio,
        'scrollFlingMultiplier': _scrollFlingMultiplier,
        'scrollFriction': _scrollFriction,
        'scrollPhysicsTuned': true,
        'txtSplitByParagraph': _txtSplitByParagraph,
        'txtParagraphsPerChapter': _txtParagraphsPerChapter,
        'txtLinesPerChapter': _txtLinesPerChapter,
        'edgeChapterSwitch': _edgeChapterSwitch,
        'edgeSwipeThreshold': _edgeSwipeThreshold,
        'themeFontFamily': _themeFontFamily,
        'themeFontScale': _themeFontScale,
        'epubFontFamily': _epubFontFamily,
        'importedFonts': _importedFonts,
      };
      // 异步写盘：不阻塞 UI 线程（滑块拖动等高频更新场景不卡顿）
      await file.writeAsString(jsonEncode(json));
    } catch (e) {
      debugPrint('保存配置失败: $e');
    }
  }

  /// 防抖保存：高频更新（滑块拖动）时合并写盘，
  /// 最后一次更新后 [_saveDebounceDelay] 毫秒才真正写盘
  Timer? _saveDebounce;

  static const Duration _saveDebounceDelay = Duration(milliseconds: 300);

  /// 立即保存（防抖取消）：开关切换等低频操作调用
  Future<void> saveNow() async {
    _saveDebounce?.cancel();
    _saveDebounce = null;
    await _save();
  }

  /// 防抖保存：滑块拖动等高频操作调用，只更新内存不等待写盘
  void saveDebounced() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(_saveDebounceDelay, () {
      _save();
    });
  }

  Future<File> _getConfigFile() async {
    final appDir = await getApplicationDocumentsDirectory();
    return File('${appDir.path}${Platform.pathSeparator}app_config.json');
  }
}
