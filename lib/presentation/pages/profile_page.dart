import 'package:flutter/material.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/app_navigator.dart';
import '../../core/themes/theme_controller.dart';
import 'preferences_page.dart';
import 'settings_page.dart';
import '../widgets/import_file_action.dart';
import '../widgets/pressable.dart';

class ProfilePage extends StatefulWidget {
  /// 页面滚动方向回调（正=向下滚，负=向上滚），MainScreen 据此隐藏/显示底部导航栏
  final ValueChanged<double>? onScroll;

  const ProfilePage({super.key, this.onScroll});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final ComicManager comicManager = ComicManager();
  final ThemeController _themeController = ThemeController();
  bool _isImporting = false;

  @override
  void initState() {
    super.initState();
    // 监听全局主题变化，切换主题时立即刷新
    _themeController.addListener(_onThemeChanged);
  }

  void _onThemeChanged() {
    if (!mounted) return;
    setState(() {});
  }

  /// 批量导入：选择多个 ZIP/EPUB/PDF 文件，按类型逐个导入
  Future<void> _importFiles() async {
    if (_isImporting || comicManager.isImporting) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('正在导入中，请稍候...')));
      return;
    }

    await pickAndImportFiles(
      context,
      onImportStarted: () {
        if (mounted) {
          setState(() {
            _isImporting = true;
          });
        }
      },
      onImportEnded: () {
        if (mounted) {
          setState(() {
            _isImporting = false;
          });
        }
      },
    );
  }

  @override
  void dispose() {
    _themeController.removeListener(_onThemeChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollUpdateNotification &&
            notification.metrics.axis == Axis.vertical) {
          final delta = notification.scrollDelta ?? 0;
          if (delta.abs() >= 0.5) {
            widget.onScroll?.call(delta);
          }
        }
        return false;
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('我的'),
          elevation: 0,
          backgroundColor: c.appBarBackground,
          foregroundColor: c.appBarForeground,
        ),
        body: Container(
          color: c.scaffoldBackground,
          child: ListView(
            padding: const EdgeInsets.all(0),
            children: [
              // 顶部偏好区：统一入口（主题颜色 / 字体设置 / 阅读偏好）
              Container(
                color: c.cardBackground,
                margin: const EdgeInsets.only(bottom: 10),
                child: Column(
                  children: [
                    _buildMenuItem(
                      icon: Icons.tune,
                      title: '偏好',
                      subtitle: '主题颜色 / 字体设置 / 阅读偏好',
                      onTap: () {
                        AppNavigator.push(context, const PreferencesPage());
                      },
                    ),
                  ],
                ),
              ),
              Container(
                color: c.cardBackground,
                margin: const EdgeInsets.only(bottom: 10),
                child: Column(
                  children: [
                    _buildMenuItem(
                      icon: Icons.file_download,
                      title: '导入文件',
                      subtitle: '支持 PDF / ZIP 漫画 / EPUB 电子书 / TXT，可批量导入',
                      onTap: _importFiles,
                      isLoading: _isImporting,
                    ),
                  ],
                ),
              ),
              Container(
                color: c.cardBackground,
                margin: const EdgeInsets.only(bottom: 10),
                child: Column(
                  children: [
                    _buildMenuItem(
                      icon: Icons.settings,
                      title: '设置',
                      subtitle: '应用设置',
                      onTap: () {
                        AppNavigator.push(context, const SettingsPage());
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMenuItem({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool isLoading = false,
  }) {
    final c = _themeController.colors;
    return Pressable(
      onTap: isLoading ? null : onTap,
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
              child: Center(
                child: isLoading
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.accent,
                        ),
                      )
                    : Icon(icon, color: c.iconColor, size: 20),
              ),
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
            if (!isLoading) Icon(Icons.chevron_right, color: c.secondaryText),
          ],
        ),
      ),
    );
  }
}
