import 'package:flutter/material.dart';
import '../utils/app_config.dart';
import 'app_colors.dart';

/// 全局主题控制器
///
/// 通过 [ChangeNotifier] 暴露当前主题，UI 用 [ListenableBuilder] / [AnimatedBuilder]
/// 监听变化即可自动刷新。修改主题调用 [setMode]，会同时持久化到本地配置。
class ThemeController extends ChangeNotifier {
  ThemeController._internal();
  static final ThemeController _instance = ThemeController._internal();
  factory ThemeController() => _instance;

  final AppConfig _appConfig = AppConfig();

  AppThemeMode _mode = AppThemeMode.light;
  AppThemeMode get mode => _mode;

  /// 当前主题对应的配色方案
  AppColorScheme get colors => AppColorScheme.forMode(_mode);

  /// 主题字体大小缩放比例（全局 UI 文字）
  double get themeFontScale => _appConfig.themeFontScale;

  /// 应用启动时调用，从本地读取上次保存的主题
  Future<void> load() async {
    await _appConfig.load();
    _mode = _appConfig.themeMode;
    notifyListeners();
  }

  /// 切换主题（持久化 + 通知监听者）
  Future<void> setMode(AppThemeMode mode) async {
    if (_mode == mode) return;
    _mode = mode;
    notifyListeners();
    await _appConfig.setThemeMode(mode);
  }

  /// 强制通知所有监听者刷新（主题字体等配置变更时使用）
  Future<void> refresh() async {
    notifyListeners();
  }

  /// 该主题是否为深色（决定 Material 组件用深色还是浅色配色）
  static bool _isDarkMode(AppThemeMode mode) {
    switch (mode) {
      case AppThemeMode.light:
      case AppThemeMode.eyeCare:
      case AppThemeMode.lightYellow:
      case AppThemeMode.sepia:
        return false;
      default:
        return true;
    }
  }

  /// 根据当前主题构造 MaterialApp 用的 [ThemeData]
  ThemeData toThemeData() {
    final c = colors;
    final brightness = _isDarkMode(_mode) ? Brightness.dark : Brightness.light;
    final themeFont = _appConfig.themeFontFamily;
    final isDark = brightness == Brightness.dark;
    final base = ColorScheme.fromSeed(
      seedColor: c.accent,
      brightness: brightness,
    ).copyWith(
      primary: c.accent,
      onPrimary:
          ThemeData.estimateBrightnessForColor(c.accent) == Brightness.dark
          ? Colors.white
          : const Color(0xFF1D1B20),
      surface: c.cardBackground,
      onSurface: c.primaryText,
      onSurfaceVariant: c.secondaryText,
      outline: c.divider,
      outlineVariant: c.divider,
      surfaceContainerLowest: c.scaffoldBackground,
      surfaceContainerLow: c.cardBackground,
      surfaceContainer: c.cardBackground,
      surfaceContainerHigh: c.cardBackground,
      surfaceContainerHighest: c.iconBackground,
    );
    return ThemeData(
      brightness: brightness,
      scaffoldBackgroundColor: c.scaffoldBackground,
      fontFamily: themeFont,
      colorScheme: base,
      appBarTheme: AppBarTheme(
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 19,
          fontWeight: FontWeight.w700,
          color: c.appBarForeground,
          fontFamily: themeFont,
        ),
      ),
      dividerColor: c.divider,
      dividerTheme: DividerThemeData(
        color: c.divider,
        thickness: 0.7,
        space: 1,
      ),
      textTheme: TextTheme(
        bodyLarge: TextStyle(color: c.primaryText, fontFamily: themeFont),
        bodyMedium: TextStyle(color: c.primaryText, fontFamily: themeFont),
        bodySmall: TextStyle(color: c.secondaryText, fontFamily: themeFont),
      ),
      iconTheme: IconThemeData(color: c.iconColor),
      cardTheme: CardThemeData(
        color: c.cardBackground,
        surfaceTintColor: Colors.transparent,
        elevation: isDark ? 0 : 0.5,
        shadowColor: Colors.black.withValues(alpha: 0.10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: c.divider.withValues(alpha: 0.55)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.primaryButton,
          foregroundColor:
              ThemeData.estimateBrightnessForColor(c.primaryButton) ==
                  Brightness.dark
              ? Colors.white
              : const Color(0xFF1D1B20),
          minimumSize: const Size(0, 44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.accent,
          side: BorderSide(color: c.divider.withValues(alpha: 0.9)),
          minimumSize: const Size(0, 44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.accent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
          ),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: false,
        hintStyle: TextStyle(color: c.secondaryText, fontSize: 14),
        prefixIconColor: c.iconColor,
        suffixIconColor: c.iconColor,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: c.divider),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: c.divider),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: c.accent, width: 1.6),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 88),
        backgroundColor: c.primaryText,
        contentTextStyle: TextStyle(
          color: c.scaffoldBackground,
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
        ),
        actionTextColor: isDark ? c.accent : const Color(0xFF9EC3FF),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.cardBackground,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
        ),
        titleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: c.primaryText,
        ),
        contentTextStyle: TextStyle(
          fontSize: 13.5,
          color: c.secondaryText,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.cardBackground,
        surfaceTintColor: Colors.transparent,
        showDragHandle: false,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: c.iconBackground,
        selectedColor: c.accent.withValues(alpha: 0.18),
        side: BorderSide(color: c.divider.withValues(alpha: 0.6)),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        labelStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          color: c.primaryText,
        ),
        secondaryLabelStyle: TextStyle(color: c.accent),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: c.accent,
        inactiveTrackColor: c.iconBackground,
        thumbColor: c.accent,
        overlayColor: c.accent.withValues(alpha: 0.12),
        trackHeight: 4,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: c.accent,
        linearTrackColor: c.iconBackground,
        circularTrackColor: c.iconBackground,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: c.iconColor,
        textColor: c.primaryText,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: c.primaryText.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: TextStyle(color: c.scaffoldBackground, fontSize: 12),
      ),
    );
  }
}
