import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../../core/services/update_service.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/app_config.dart';
import '../../core/utils/transfer_manager.dart';
import '../../core/themes/theme_controller.dart';
import '../widgets/pressable.dart';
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

String get _displayVersion => _appVersion.isEmpty ? '1.2.1' : _appVersion;

@override
void initState() {
  super.initState();
  _loadStatistics();
  _loadConfig();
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.error ?? '检查更新失败')),
      );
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
                    RadioListTile<int>(
                      title: Text(label(v)),
                      value: v,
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
    final c = _themeController.colors;
    showDialog<void>(
      context: context,
      builder: (context) {
        return ListenableBuilder(
          listenable: TransferManager.instance,
          builder: (context, _) {
            final tm = TransferManager.instance;
            final typeName = switch (tm.taskType) {
              'import' => '导入',
              'restore' => '恢复',
              _ => '',
            };
            return AlertDialog(
              title: Text(typeName.isEmpty ? '传输进度' : '$typeName进度'),
              content: tm.isActive
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        LinearProgressIndicator(value: tm.progress),
                        const SizedBox(height: 12),
                        Text(
                          '${(tm.progress * 100).round()}%  '
                          '(${tm.done}/${tm.total})',
                          style: TextStyle(
                            fontSize: 14,
                            color: c.primaryText,
                          ),
                        ),
                        if (tm.current.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            '正在处理：${tm.current}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: c.secondaryText),
                          ),
                        ],
                        if (tm.message.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            tm.message,
                            style: TextStyle(fontSize: 12, color: c.secondaryText),
                          ),
                        ],
                      ],
                    )
                  : Text(
                      '当前没有进行中的任务',
                      style: TextStyle(color: c.secondaryText),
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

  /// 传输设置弹窗：导入线程数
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
          content: const Text('确定要清除所有漫画和书签吗？此操作不可撤销。'),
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
              child: const Text('清除'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _clearAllData() async {
    try {
      await comicManager.clearAllData();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('所有数据已清除')));
      _loadStatistics();
    } catch (e) {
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
                    icon: Icons.delete_forever,
                    title: '清除所有数据',
                    subtitle: '清除所有漫画和书签',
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
