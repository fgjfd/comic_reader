import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import '../../core/services/update_service.dart';
import '../../core/utils/app_config.dart';
import '../../core/utils/app_data_manager.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/download_manager.dart';
import '../../core/utils/storage_paths.dart';
import '../../core/themes/theme_controller.dart';
import '../widgets/pressable.dart';
import '../widgets/transfer_progress_dialog.dart';
import '../widgets/update_dialog.dart';
import 'comic_manage_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final ComicManager comicManager = ComicManager();
  final AppConfig appConfig = AppConfig();
  final ThemeController _themeController = ThemeController();
  int _comicCount = 0;
  int _chapterCount = 0;
  int _imageCount = 0;
  ImportMode _importMode = ImportMode.progressive;
  int _epubPrefetchChapters = 8;
  int _importThreads = 2;
  String _appVersion = '';
  bool _checkingUpdate = false;
  String _defaultDownloadPath = '';
  String _currentDownloadPath = '';
  String _appDataRootPath = '';
  String? _customDownloadPath;

  String get _displayVersion => _appVersion.isEmpty ? '1.20.1' : _appVersion;

  @override
  void initState() {
    super.initState();
    _loadStatistics();
    _loadConfig();
    _loadStoragePaths();
    _loadAppVersion();
    // 监听全局主题变化，切换主题时立即刷新当前页面
    _themeController.addListener(_onThemeChanged);
  }

  Future<void> _loadAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() {
        _appVersion = info.version;
      });
    } catch (_) {
      // 读取失败时使用内置默认版本号
    }
  }

  Future<void> _checkUpdate() async {
    if (_checkingUpdate) return;
    setState(() {
      _checkingUpdate = true;
    });
    try {
      final result = await UpdateService.instance.checkForUpdate(force: true);
      if (!mounted) return;
      if (result.isError) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(result.error ?? '检查更新失败')));
        return;
      }
      if (result.hasUpdate && result.release != null) {
        await showUpdateDialog(context, result);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已是最新版本 v${result.currentVersion}')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _checkingUpdate = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _themeController.removeListener(_onThemeChanged);
    super.dispose();
  }

  /// 主题变化回调：触发重建
  void _onThemeChanged() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _loadConfig() async {
    await appConfig.load();
    setState(() {
      _importMode = appConfig.importMode;
      _epubPrefetchChapters = appConfig.epubPrefetchChapters;
      _importThreads = appConfig.importThreads;
    });
  }

  Future<void> _loadStoragePaths() async {
    try {
      final root = await StoragePaths.appRootPath();
      final defaultPath = await StoragePaths.defaultDownloadPath();
      final currentPath = await StoragePaths.currentDownloadPath();
      if (!mounted) return;
      setState(() {
        _appDataRootPath = root;
        _defaultDownloadPath = defaultPath;
        _currentDownloadPath = currentPath;
        final custom = appConfig.downloadPath?.trim();
        _customDownloadPath = custom == null || custom.isEmpty ? null : custom;
      });
    } catch (e) {
      debugPrint('读取存储位置失败: $e');
    }
  }

  Future<void> _showDownloadLocationDialog() async {
    await _loadStoragePaths();
    if (!mounted) return;
    final isCustom = _customDownloadPath != null;
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final c = _themeController.colors;
        return AlertDialog(
          title: const Text('下载位置'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _pathLabel('默认位置'),
                SelectableText(
                  _defaultDownloadPath,
                  style: TextStyle(fontSize: 12, color: c.secondaryText),
                ),
                const SizedBox(height: 12),
                _pathLabel('当前位置'),
                SelectableText(
                  isCustom ? _currentDownloadPath : '$_currentDownloadPath（默认）',
                  style: TextStyle(fontSize: 12, color: c.primaryText),
                ),
                const SizedBox(height: 12),
                Text(
                  '更改下载位置仅影响之后的新下载任务；已下载的漫画保留在原位置，不受影响。',
                  style: TextStyle(fontSize: 12, color: c.secondaryText),
                ),
              ],
            ),
          ),
          actions: [
            if (isCustom)
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, 'reset'),
                child: const Text('恢复默认'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, 'change'),
              child: const Text('更改位置'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
    if (action == 'reset') {
      await _applyDownloadLocation(null);
    } else if (action == 'change') {
      await _pickDownloadLocation();
    }
  }

  Widget _pathLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: _themeController.colors.primaryText,
        ),
      ),
    );
  }

  Future<void> _pickDownloadLocation() async {
    try {
      if (!await StoragePaths.hasManageStoragePermission()) {
        if (!mounted) return;
        final go = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('需要文件访问权限'),
            content: const Text(
              '选择自定义下载位置需要访问共享文件夹的权限。授权后返回本页，再次点击「更改位置」即可选择文件夹。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('去授权'),
              ),
            ],
          ),
        );
        if (go != true) return;
        final granted = await StoragePaths.requestManageStoragePermission();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              granted
                  ? '已获得文件访问权限，请再次点击「更改位置」选择文件夹'
                  : '请在系统设置中允许访问所有文件，然后返回并再次点击「更改位置」',
            ),
          ),
        );
        return;
      }
      final selected = await FilePicker.platform.getDirectoryPath(
        dialogTitle: '选择漫画下载文件夹',
      );
      if (selected == null || selected.trim().isEmpty) return;
      await _applyDownloadLocation(selected);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('选择目录失败: $e')));
    }
  }

  Future<void> _applyDownloadLocation(String? path) async {
    if (path != null) {
      final normalized = p.normalize(path.trim());
      final error = await StoragePaths.validateDownloadDir(normalized);
      if (error != null) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error)));
        return;
      }
      final defaultPath = p.normalize(await StoragePaths.defaultDownloadPath());
      await appConfig.setDownloadPath(normalized == defaultPath ? null : normalized);
    } else {
      await appConfig.setDownloadPath(null);
    }
    await DownloadManager.instance.refreshDownloadDirectory();
    await _loadStoragePaths();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _customDownloadPath == null ? '已恢复默认下载位置' : '下载位置已更新',
        ),
      ),
    );
  }

  Future<void> _showAppDataLocationDialog() async {
    await _loadStoragePaths();
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final c = _themeController.colors;
        return AlertDialog(
          title: const Text('软件数据位置'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '所有软件与站点数据统一存放在下面这个应用数据文件夹中：',
                  style: TextStyle(fontSize: 13, color: c.primaryText),
                ),
                const SizedBox(height: 8),
                SelectableText(
                  _appDataRootPath,
                  style: TextStyle(fontSize: 12, color: c.secondaryText),
                ),
                const SizedBox(height: 12),
                Text(
                  '包括：书架数据、设置、阅读进度、历史与收藏、书签、分组、导入的站点脚本、在线缓存和下载任务。\n'
                  '漫画默认下载到该目录下的 comics 文件夹，也可以在「下载位置」中改为其它文件夹。',
                  style: TextStyle(fontSize: 12, height: 1.5, color: c.secondaryText),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _loadStatistics() async {
    try {
      final comics = await comicManager.loadComics();
      if (!mounted) return;
      setState(() {
        _comicCount = comics.length;
        _chapterCount = comics.fold(
          0,
          (sum, comic) => sum + comic.chapters.length,
        );
        _imageCount = comics.fold(
          0,
          (sum, comic) =>
              sum +
              comic.chapters.fold(
                0,
                (sum, chapter) => sum + chapter.images.length,
              ),
        );
      });
    } catch (e) {
      debugPrint('加载统计数据失败: $e');
    }
  }

  void _showImportModeDialog() {
    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text('导入配置'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RadioGroup<ImportMode>(
                    groupValue: _importMode,
                    onChanged: (value) {
                      setState(() {
                        _importMode = value!;
                      });
                    },
                    child: Column(
                      children: [
                        RadioListTile<ImportMode>(
                          title: const Text('渐进式加载'),
                          subtitle: const Text('先加载前10章图片尺寸，其余后台加载'),
                          value: ImportMode.progressive,
                        ),
                        RadioListTile<ImportMode>(
                          title: const Text('一次性加载'),
                          subtitle: const Text('导入时加载所有图片尺寸'),
                          value: ImportMode.allAtOnce,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
                TextButton(
                  onPressed: () async {
                    await appConfig.setImportMode(_importMode);
                    Navigator.pop(context);
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(const SnackBar(content: Text('配置已保存')));
                  },
                  child: const Text('保存'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// 章节预存数量选择弹层
  void _showPrefetchDialog() {
    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            String label(int v) {
              if (v == 0) return '不预存';
              if (v < 0) return '全部预存';
              return '前后各 $v 章';
            }

            return AlertDialog(
              title: const Text('章节预存'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '阅读时提前缓存章节内容，\n减少滑动到章节边界时的卡顿',
                    style: TextStyle(
                      fontSize: 13,
                      color: _themeController.colors.secondaryText,
                    ),
                  ),
                  const SizedBox(height: 8),
                  RadioGroup<int>(
                    groupValue: _epubPrefetchChapters,
                    onChanged: (value) {
                      setState(() {
                        _epubPrefetchChapters = value!;
                      });
                    },
                    child: Column(
                      children: [
                        for (final v in [0, 2, 4, 8, 16, -1])
                          RadioListTile<int>(title: Text(label(v)), value: v),
                      ],
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
                TextButton(
                  onPressed: () async {
                    await appConfig.setEpubPrefetchChapters(
                      _epubPrefetchChapters,
                    );
                    Navigator.pop(context);
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(const SnackBar(content: Text('配置已保存')));
                  },
                  child: const Text('保存'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// 传输进度查看弹窗（实时反映导入任务进度）
  void _showTransferStatus() {
    showTransferProgressDialog(context);
  }

  void _showTransferSettings() {
    final c = _themeController.colors;
    showDialog<void>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            Widget chip(int value, int selected, ValueChanged<int> onTap) {
              final isSel = value == selected;
              return GestureDetector(
                onTap: () => onTap(value),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: isSel
                        ? c.accent.withValues(alpha: 0.15)
                        : c.iconBackground,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isSel ? c.accent : c.divider,
                      width: 1,
                    ),
                  ),
                  child: Text(
                    '$value',
                    style: TextStyle(
                      fontSize: 14,
                      color: isSel ? c.accent : c.primaryText,
                      fontWeight: isSel ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                ),
              );
            }

            return AlertDialog(
              title: const Text('传输设置'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '导入线程数',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: c.primaryText,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '同时导入的文件数，越多越快但占用资源越高',
                    style: TextStyle(fontSize: 12, color: c.secondaryText),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [1, 2, 4, 6, 8].map((v) {
                      return chip(v, _importThreads, (value) {
                        setState(() => _importThreads = value);
                        appConfig.setImportThreads(value);
                      });
                    }).toList(),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('关闭'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showClearAllDataConfirmDialog() {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('确认清除所有数据'),
          content: const SingleChildScrollView(
            child: Text(
              '将删除所有站点数据和软件数据：\n'
              '• 书架漫画与已下载漫画文件\n'
              '• 阅读进度、历史记录、收藏与书签\n'
              '• 自定义分组、导入的站点脚本、在线缓存\n'
              '• 下载任务与全部设置\n\n'
              '自定义下载目录中仅删除本应用下载的漫画文件夹，不会删除其它文件。\n'
              '此操作不可撤销。',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () async {
                Navigator.pop(context);
                await _clearAllData();
              },
              child: const Text('全部清除'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _clearAllData() async {
    try {
      await AppDataManager.clearAllData();
      if (!mounted) return;
      await _themeController.load();
      await _loadConfig();
      await _loadStoragePaths();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('所有站点数据和软件数据已清除')));
      await _loadStatistics();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('清除失败: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    // 从全局主题控制器取当前配色，所有颜色统一从这里取
    final c = _themeController.colors;
    return Scaffold(
      appBar: AppBar(
        title: const Text('设置'),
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
              padding: const EdgeInsets.all(20),
              margin: const EdgeInsets.only(bottom: 10),
              child: Column(
                children: [
                  Text(
                    '漫画库统计',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: c.primaryText,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _buildStatItem('漫画', _comicCount.toString()),
                      _buildStatItem('章节', _chapterCount.toString()),
                      _buildStatItem('图片', _imageCount.toString()),
                    ],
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
                    icon: Icons.checklist,
                    title: '管理漫画',
                    subtitle: '多选删除漫画',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const ComicManagePage(),
                        ),
                      ).then((_) => _loadStatistics());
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
                    icon: Icons.settings_applications,
                    title: '导入配置',
                    subtitle: _importMode == ImportMode.progressive
                        ? '渐进式加载（推荐）'
                        : '一次性加载',
                    onTap: _showImportModeDialog,
                  ),
                  _buildMenuItem(
                    icon: Icons.library_books_outlined,
                    title: '章节预存',
                    subtitle: _epubPrefetchChapters == 0
                        ? '不预存'
                        : _epubPrefetchChapters < 0
                        ? '全部预存'
                        : '前后各 $_epubPrefetchChapters 章',
                    onTap: _showPrefetchDialog,
                  ),
                  _buildMenuItem(
                    icon: Icons.pending_actions_outlined,
                    title: '传输进度',
                    subtitle: '实时查看导入任务进度',
                    onTap: _showTransferStatus,
                  ),
                  _buildMenuItem(
                    icon: Icons.speed_outlined,
                    title: '传输设置',
                    subtitle: '导入线程 $_importThreads 个',
                    onTap: _showTransferSettings,
                  ),
                  _buildMenuItem(
                    icon: Icons.folder_outlined,
                    title: '下载位置',
                    subtitle: _customDownloadPath == null
                        ? '默认位置：$_defaultDownloadPath（点击更改）'
                        : '当前位置：$_currentDownloadPath\n默认位置：$_defaultDownloadPath',
                    onTap: _showDownloadLocationDialog,
                  ),
                  _buildMenuItem(
                    icon: Icons.folder_special_outlined,
                    title: '软件数据位置',
                    subtitle: '统一存放：$_appDataRootPath',
                    onTap: _showAppDataLocationDialog,
                  ),
                  _buildMenuItem(
                    icon: Icons.delete_forever,
                    title: '清除所有数据',
                    subtitle: '清除所有站点数据、漫画、历史、缓存和设置',
                    onTap: _showClearAllDataConfirmDialog,
                  ),
                  _buildMenuItem(
                    icon: Icons.system_update_alt,
                    title: '检查更新',
                    subtitle: _checkingUpdate
                        ? '正在检查最新版本...'
                        : '当前 v$_displayVersion · 从 GitHub Releases 检查',
                    onTap: _checkUpdate,
                  ),
                  _buildMenuItem(
                    icon: Icons.info,
                    title: '关于',
                    subtitle: '版本信息',
                    onTap: () {
                      showAboutDialog(
                        context: context,
                        applicationName: '鲸阅',
                        applicationVersion: _displayVersion,
                        applicationIcon: const Icon(Icons.book, size: 48),
                        applicationLegalese: '© 2026 鲸阅',
                        children: const [Text('一个简单的本地漫画阅读应用')],
                      );
                    },
                  ),
                ],
              ),
            ),
            // 版本号显示（便于确认安装的是否为新版）
            Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: Center(
                child: Text(
                  '鲸阅 v$_displayVersion',
                  style: TextStyle(fontSize: 12, color: c.secondaryText),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatItem(String label, String value) {
    final c = _themeController.colors;
    return Column(
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: c.primaryText,
          ),
        ),
        const SizedBox(height: 4),
        Text(label, style: TextStyle(fontSize: 12, color: c.secondaryText)),
      ],
    );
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
}
