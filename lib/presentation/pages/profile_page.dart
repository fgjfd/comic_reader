import 'dart:async';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import '../../core/utils/zip_importer.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/app_navigator.dart';
import '../../core/themes/theme_controller.dart';
import 'preferences_page.dart';
import 'settings_page.dart';
import '../widgets/import_progress_dialog.dart';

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
  StreamController<ImportProgress>? _progressController;
  bool _importDialogOpen = false;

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

    FilePickerResult? result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip', 'cbz', 'epub', 'pdf', 'txt'],
      allowMultiple: true,
    );
    if (result == null || result.files.isEmpty) return;

    final files = result.files
        .map((f) => f.path)
        .where((p) => p != null)
        .cast<String>()
        .toList();

    await _runBatchImport(files);
  }

  /// 执行批量导入并展示进度（文件选择与文件浏览页共用）
  Future<void> _runBatchImport(List<String> files) async {
    if (files.isEmpty) return;

    setState(() {
      _isImporting = true;
    });

    _progressController = StreamController<ImportProgress>.broadcast();
    // 记录进度对话框是否还开着（后台运行/外部关闭后为 false）
    _importDialogOpen = true;
    showImportProgressDialog(
      context,
      controller: _progressController!,
      title: '正在导入文件',
      onDialogClosed: () {
        _importDialogOpen = false;
      },
    );

    try {
      final result = await comicManager.importPaths(
        files,
        onProgress: (progress) {
          _progressController?.add(progress);
        },
      );

      if (!mounted) return;
      // 只在进度对话框还开着时关闭它，避免误关当前页面
      if (_importDialogOpen) {
        if (Navigator.of(context, rootNavigator: true).canPop()) {
          Navigator.of(context, rootNavigator: true).pop();
        }
        _importDialogOpen = false;
      }

      final msg = result.errors.isEmpty
          ? '成功导入 ${result.success} 个文件'
          : '成功导入 ${result.success} 个，失败 ${result.errors.length} 个\n${result.errors.join('\n')}';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg, maxLines: 5),
          duration: const Duration(seconds: 4),
        ),
      );
    } finally {
      await _progressController?.close();
      _progressController = null;

      if (mounted) {
        setState(() {
          _isImporting = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _themeController.removeListener(_onThemeChanged);
    _progressController?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollUpdateNotification) {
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
    return GestureDetector(
      onTap: isLoading ? null : onTap,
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
