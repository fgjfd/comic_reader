import 'package:flutter/material.dart';
import '../../core/themes/theme_controller.dart';
import '../../core/themes/app_colors.dart';
import '../../core/utils/app_config.dart';
import '../widgets/font_settings_dialog.dart';
import '../widgets/pressable.dart';
import 'download_settings_page.dart';
import 'reading_preferences_page.dart';
import 'txt_settings_page.dart';
import 'gesture_settings_page.dart';
import 'theme_settings_page.dart';
import 'vibration_settings_page.dart';

/// 偏好页：主题颜色 / 字体设置 / 阅读偏好 的统一入口
class PreferencesPage extends StatefulWidget {
  const PreferencesPage({super.key});

  @override
  State<PreferencesPage> createState() => _PreferencesPageState();
}

class _PreferencesPageState extends State<PreferencesPage> {
  final ThemeController _themeController = ThemeController();
  AppThemeMode _themeMode = AppThemeMode.light;

  @override
  void initState() {
    super.initState();
    _themeMode = _themeController.mode;
    _themeController.addListener(_onThemeChanged);
  }

  @override
  void dispose() {
    _themeController.removeListener(_onThemeChanged);
    super.dispose();
  }

  void _onThemeChanged() {
    if (!mounted) return;
    setState(() {
      _themeMode = _themeController.mode;
    });
  }

  Widget _buildMenuItem({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final c = _themeController.colors;
    return Pressable(
      onTap: onTap,
      pressedScale: 0.99,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.divider, width: 1)),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: c.iconBackground,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Center(child: Icon(icon, color: c.iconColor, size: 20)),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      color: c.primaryText,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 14, color: c.secondaryText),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: c.secondaryText),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return Scaffold(
      appBar: AppBar(
        title: const Text('偏好'),
        elevation: 0,
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
      ),
      body: Container(
        color: c.scaffoldBackground,
        child: ListView(
          padding: const EdgeInsets.all(0),
          children: [
            Container(
              color: c.cardBackground,
              margin: const EdgeInsets.only(bottom: 10),
              child: Column(
                children: [
                  _buildMenuItem(
                    icon: Icons.palette,
                    title: '主题颜色',
                    subtitle: AppColorScheme.displayName(_themeMode),
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const ThemeSettingsPage(),
                        ),
                      );
                    },
                  ),
                  _buildMenuItem(
                    icon: Icons.font_download_outlined,
                    title: '字体设置',
                    subtitle: '主题字体 / 电子书字体 / 导入字体',
                    onTap: () {
                      showDialog(
                        context: context,
                        builder: (context) => const FontSettingsDialog(),
                      );
                    },
                  ),
                  _buildMenuItem(
                    icon: Icons.menu_book_outlined,
                    title: '阅读偏好',
                    subtitle: '漫画阅读方式 / 滑动切章 / PDF 翻页模式 / 渲染参数',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const ReadingPreferencesPage(),
                        ),
                      );
                    },
                  ),
                  _buildMenuItem(
                    icon: Icons.vibration_rounded,
                    title: '震动',
                    subtitle: '点击震动开关 / 震动样式 / 强度调节',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const VibrationSettingsPage(),
                        ),
                      );
                    },
                  ),
                  _buildMenuItem(
                    icon: Icons.download_for_offline_outlined,
                    title: '下载设置',
                    subtitle:
                        '多线程下载 · 当前 ${AppConfig().downloadThreads} 线程 / 每本并行 ${AppConfig().downloadChapterConcurrency} 章（均最多 4）',
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const DownloadSettingsPage(),
                        ),
                      );
                      if (mounted) setState(() {});
                    },
                  ),
                  _buildMenuItem(
                    icon: Icons.swipe,
                    title: '手势灵敏度',
                    subtitle: '切章速度 / 导航切换 / 阅读滚动',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const GestureSettingsPage(),
                        ),
                      );
                    },
                  ),
                  _buildMenuItem(
                    icon: Icons.notes,
                    title: 'TXT 设置',
                    subtitle: '章节拆分方式 / 每章数量',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const TxtSettingsPage(),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
