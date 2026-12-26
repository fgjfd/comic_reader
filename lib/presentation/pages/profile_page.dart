import 'package:flutter/material.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/transfer_manager.dart';
import '../../core/utils/app_navigator.dart';
import '../../core/themes/theme_controller.dart';
import 'download_manager_page.dart';
import 'donation_page.dart';
import 'favorites_page.dart';
import 'preferences_page.dart';
import 'settings_page.dart';
import 'source_search_page.dart';
import '../widgets/import_file_action.dart';
import '../widgets/pressable.dart';
import '../widgets/transfer_progress_dialog.dart';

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
  final TransferManager _transferManager = TransferManager.instance;
  bool _isImporting = false;

  bool get _isImportingNow =>
      _isImporting || comicManager.isImporting || _transferManager.isActive;

  @override
  void initState() {
    super.initState();
    _isImporting = _isImportingNow;
    _transferManager.addListener(_onTransferChanged);
    // 监听全局主题变化，切换主题时立即刷新
    _themeController.addListener(_onThemeChanged);
  }

  void _onThemeChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _onTransferChanged() {
    if (!mounted) return;
    setState(() {});
  }

  /// 批量导入：选择多个 ZIP/CBZ/EPUB/PDF/TXT 文件，按类型逐个导入
  Future<void> _importFiles() async {
    // 后台导入进行中：再次点击打开传输进度，方便随时查看/继续导入
    if (_isImportingNow) {
      showTransferProgressDialog(context);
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
    _transferManager.removeListener(_onTransferChanged);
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
                      subtitle: '主题 / 字体 / 震动 / 阅读偏好',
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
                      subtitle: 'PDF/ZIP/CBZ/EPUB/TXT 批量导入，支持后台运行',
                      onTap: _importFiles,
                      isLoading: _isImportingNow,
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
                      icon: Icons.download_for_offline_outlined,
                      title: '下载管理',
                      subtitle: '查看下载任务、速度和剩余时间',
                      onTap: () {
                        AppNavigator.push(context, const DownloadManagerPage());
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
                      icon: Icons.public,
                      title: '在线漫画源',
                      subtitle:
                          '漫蛙1/2/3 / 拷贝漫画 / 漫画1234 / 小包子 / G社漫画 / 好多漫 · 分类浏览与导入站点脚本',
                      onTap: () {
                        AppNavigator.push(context, const SourceSearchPage());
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
                      icon: Icons.star_outline_rounded,
                      title: '我的收藏',
                      subtitle: '在线阅读收藏，点击回到上次阅读位置',
                      onTap: () {
                        AppNavigator.push(context, const FavoritesPage());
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
                      icon: Icons.volunteer_activism_outlined,
                      title: '赞赏',
                      subtitle: '感谢支持，微信扫码赞赏',
                      onTap: () {
                        AppNavigator.push(context, const DonationPage());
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
      // 导入中仍可点击（打开后台传输进度），不置灰回调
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
