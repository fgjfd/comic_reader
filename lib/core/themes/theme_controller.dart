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
    return ThemeData(
      brightness: brightness,
      scaffoldBackgroundColor: c.scaffoldBackground,
      fontFamily: themeFont,
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: c.accent,
            brightness: brightness,
          ).copyWith(
            primary: c.accent,
            onPrimary:
                ThemeData.estimateBrightnessForColor(c.accent) ==
                    Brightness.dark
                ? Colors.white
                : const Color(0xFF1D1B20),
            surface: c.cardBackground,
            onSurface: c.primaryText,
            onSurfaceVariant: c.secondaryText,
            outlineVariant: c.divider,
            surfaceContainerLowest: c.scaffoldBackground,
            surfaceContainerLow: c.cardBackground,
            surfaceContainer: c.cardBackground,
            surfaceContainerHigh: c.cardBackground,
            surfaceContainerHighest: c.iconBackground,
          ),
      appBarTheme: AppBarTheme(
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
        elevation: 0,
      ),
      dividerColor: c.divider,
      textTheme: TextTheme(
        bodyLarge: TextStyle(color: c.primaryText, fontFamily: themeFont),
        bodyMedium: TextStyle(color: c.primaryText, fontFamily: themeFont),
        bodySmall: TextStyle(color: c.secondaryText, fontFamily: themeFont),
      ),
      iconTheme: IconThemeData(color: c.iconColor),
    );
  }
}
