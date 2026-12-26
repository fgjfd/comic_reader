import 'package:flutter/material.dart';

import '../../../core/models/comic_model.dart';
import '../../../core/themes/app_colors.dart';
import '../../../core/themes/theme_controller.dart';
import '../../../core/utils/app_config.dart';
import '../../../core/utils/comic_manager.dart';
import '../../../core/utils/download_manager.dart';
import '../../../core/utils/haptics.dart';
import '../widgets/pressable.dart';
import 'comic_detail_page.dart';
import 'download_settings_page.dart';

/// 我的 → 下载管理：查看后台下载任务、速度/剩余时间、暂停/继续/重试
class DownloadManagerPage extends StatefulWidget {
  const DownloadManagerPage({super.key});

  @override
  State<DownloadManagerPage> createState() => _DownloadManagerPageState();
}

class _DownloadManagerPageState extends State<DownloadManagerPage> {
  final ThemeController _themeController = ThemeController();
  final DownloadManager _manager = DownloadManager.instance;

  @override
  void initState() {
    super.initState();
    _themeController.addListener(_onChanged);
    _manager.addListener(_onChanged);
    _manager.init();
  }

  @override
  void dispose() {
    _themeController.removeListener(_onChanged);
    _manager.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _openDownloadSettings() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const DownloadSettingsPage()),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openComic(DownloadTask task) async {
    final manager = ComicManager();
    try {
      await manager.loadComics();
    } catch (_) {}
    Comic? comic;
    for (final c in manager.comics) {
      if (c.name == task.comicDirName) {
        comic = c;
        break;
      }
    }
    if (!mounted) return;
    if (comic == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('未在书架中找到该漫画，可能已被移出书架')));
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ComicDetailPage(comic: comic!)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    final tasks = _manager.tasks;
    final completed = tasks.where((t) => t.isCompleted).length;
    return Scaffold(
      backgroundColor: c.scaffoldBackground,
      appBar: AppBar(
        title: Text('下载管理', style: TextStyle(color: c.appBarForeground)),
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: '下载设置',
            onPressed: _openDownloadSettings,
            icon: Icon(Icons.tune_rounded, color: c.appBarForeground),
          ),
          if (completed > 0)
            IconButton(
              tooltip: '清除已完成记录',
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                await _manager.clearCompleted();
                messenger.showSnackBar(
                  const SnackBar(content: Text('已清除完成记录（不删除书架内容）')),
                );
              },
              icon: Icon(
                Icons.cleaning_services_outlined,
                color: c.appBarForeground,
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          _buildThreadsBar(c),
          Expanded(
            child: tasks.isEmpty
                ? _buildEmpty(c)
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                    itemCount: tasks.length,
                    itemBuilder: (context, index) =>
                        _buildTaskCard(c, tasks[index]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildThreadsBar(AppColorScheme c) {
    final threads = AppConfig().downloadThreads;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Pressable(
        pressedScale: 0.99,
        enableHaptic: false,
        onTap: _openDownloadSettings,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          decoration: BoxDecoration(
            color: c.cardBackground,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: c.divider.withValues(alpha: 0.55)),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: c.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  Icons.call_split_rounded,
                  size: 19,
                  color: c.accent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '下载线程',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: c.primaryText,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      '当前 $threads 线程${threads == 2 ? '（默认）' : ''} · 可同时下载 ${DownloadManager.maxConcurrentTasks} 个任务',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: c.secondaryText),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmpty(AppColorScheme c) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                color: c.iconBackground,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Icon(
                Icons.download_done_rounded,
                size: 36,
                color: c.accent,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '暂无下载任务',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: c.primaryText,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '在漫画详情页下载公开章节后，任务会在后台继续运行。\n默认双线程下载，可同时下载 ${DownloadManager.maxConcurrentTasks} 个任务；\n退出应用后自动暂停，下次进入可继续下载。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: c.secondaryText,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTaskCard(AppColorScheme c, DownloadTask task) {
    final active = task.status == DownloadTaskStatus.downloading;
    final statusColor = switch (task.status) {
      DownloadTaskStatus.downloading => c.accent,
      DownloadTaskStatus.completed => const Color(0xFF1E9E6A),
      DownloadTaskStatus.failed => const Color(0xFFD84A4A),
      DownloadTaskStatus.paused => const Color(0xFFD98A1F),
      DownloadTaskStatus.queued => c.secondaryText,
    };
    final completedHasWarning =
        task.status == DownloadTaskStatus.completed &&
        (task.error?.isNotEmpty ?? false);
    final statusText = switch (task.status) {
      DownloadTaskStatus.downloading => task.statusMessage,
      DownloadTaskStatus.paused =>
        task.statusMessage == '正在取消…' ? '正在取消…' : '已暂停',
      DownloadTaskStatus.completed =>
        completedHasWarning ? '已完成（部分章节异常）· 已加入书架' : '已完成 · 已加入书架',
      DownloadTaskStatus.failed => task.error ?? '下载失败',
      DownloadTaskStatus.queued => '排队中',
    };
    final showSpeedEta = active || task.status == DownloadTaskStatus.queued;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.cardBackground,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.divider.withValues(alpha: 0.55)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  switch (task.status) {
                    DownloadTaskStatus.downloading => Icons.downloading_rounded,
                    DownloadTaskStatus.completed => Icons.download_done_rounded,
                    DownloadTaskStatus.failed => Icons.error_outline_rounded,
                    DownloadTaskStatus.paused => Icons.pause_rounded,
                    DownloadTaskStatus.queued => Icons.schedule_rounded,
                  },
                  color: statusColor,
                  size: 23,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: c.primaryText,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${task.sourceName} · 公开章节 ${task.completedChapters}/${task.totalChapters}',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: '更多操作',
                color: c.cardBackground,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                icon: Icon(Icons.more_horiz_rounded, color: c.secondaryText),
                onSelected: (value) async {
                  if (value == 'clear') {
                    await _manager.removeTask(task.id);
                  } else if (value == 'retry') {
                    await _manager.resume(task.id);
                  }
                },
                itemBuilder: (context) => [
                  if (task.status == DownloadTaskStatus.paused ||
                      task.status == DownloadTaskStatus.failed)
                    PopupMenuItem(
                      value: 'retry',
                      child: Row(
                        children: [
                          Icon(
                            Icons.refresh_rounded,
                            size: 18,
                            color: c.iconColor,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            task.status == DownloadTaskStatus.failed
                                ? '重试/继续'
                                : '继续下载',
                            style: TextStyle(color: c.primaryText),
                          ),
                        ],
                      ),
                    ),
                  PopupMenuItem(
                    value: 'clear',
                    child: Row(
                      children: [
                        Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: statusColor,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          task.isCompleted ? '移除记录' : '取消并删除任务',
                          style: TextStyle(color: c.primaryText),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(
              value: task.progress.clamp(0.0, 1.0),
              minHeight: 7,
              backgroundColor: c.iconBackground,
              color: statusColor,
            ),
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              Icon(Icons.circle, size: 7, color: statusColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  statusText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: statusColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                '${(task.progress * 100).clamp(0, 100).toStringAsFixed(0)}%',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: statusColor,
                ),
              ),
            ],
          ),
          if (showSpeedEta) ...[
            const SizedBox(height: 6),
            Text(
              task.status == DownloadTaskStatus.queued
                  ? '排队中，等待空闲下载位后自动开始'
                  : '${DownloadFormat.speed(task.speedBytesPerSec)} · 剩余 ${DownloadFormat.eta(task.etaSeconds)}',
              style: TextStyle(fontSize: 12, color: c.secondaryText),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            '已下载 ${task.downloadedImages}/${task.plannedImages > 0 ? task.plannedImages : '?'} 张 · ${DownloadFormat.bytes(task.downloadedBytes)}'
            '${task.skippedLockedChapters > 0 ? ' · 跳过锁定 ${task.skippedLockedChapters} 章' : ''}',
            style: TextStyle(fontSize: 11.5, color: c.secondaryText),
          ),
          if (completedHasWarning) ...[
            const SizedBox(height: 4),
            Text(
              '异常：${task.error}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                height: 1.35,
                color: const Color(0xFFD98A1F),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              if (task.status == DownloadTaskStatus.downloading)
                Expanded(
                  child: _actionButton(
                    c,
                    icon: Icons.pause_rounded,
                    label: '暂停',
                    onTap: () => _manager.pause(task.id),
                  ),
                )
              else if (task.status == DownloadTaskStatus.paused ||
                  task.status == DownloadTaskStatus.queued)
                Expanded(
                  child: _actionButton(
                    c,
                    icon: Icons.play_arrow_rounded,
                    label: '继续下载',
                    onTap: () => _manager.resume(task.id),
                  ),
                )
              else if (task.status == DownloadTaskStatus.failed)
                Expanded(
                  child: _actionButton(
                    c,
                    icon: Icons.refresh_rounded,
                    label: '重试下载',
                    onTap: () => _manager.resume(task.id),
                  ),
                )
              else if (task.status == DownloadTaskStatus.completed)
                Expanded(
                  child: _actionButton(
                    c,
                    icon: Icons.menu_book_rounded,
                    label: '查看书架漫画',
                    onTap: () => _openComic(task),
                  ),
                ),
              if (task.status == DownloadTaskStatus.downloading ||
                  task.status == DownloadTaskStatus.queued ||
                  task.status == DownloadTaskStatus.paused ||
                  task.status == DownloadTaskStatus.failed) ...[
                const SizedBox(width: 10),
                _actionButton(
                  c,
                  icon: Icons.close_rounded,
                  label: '取消',
                  outlined: true,
                  onTap: () => _manager.removeTask(task.id),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _actionButton(
    AppColorScheme c, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool outlined = false,
  }) {
    final bg = outlined ? Colors.transparent : c.accent;
    final fg = outlined ? c.secondaryText : c.scaffoldBackground;
    return Pressable(
      pressedScale: 0.98,
      enableHaptic: false,
      onTap: () {
        AppHaptics.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          border: outlined ? Border.all(color: c.divider) : null,
        ),
        child: Row(
          mainAxisSize: outlined ? MainAxisSize.min : MainAxisSize.max,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: fg),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
