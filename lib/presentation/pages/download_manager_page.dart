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
  bool _failedOnly = false;
  final Set<String> _expandedTaskIds = <String>{};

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

  Future<void> _retryAllFailed() async {
    final count = await _manager.retryAllFailed();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            count > 0 ? '已重置并重试 $count 个失败章节' : '没有需要重试的失败章节',
          ),
        ),
      );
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
    final failedTasks = tasks
        .where((t) => t.isFailedOrIncomplete || t.failedChapterCount > 0)
        .toList();
    if (_failedOnly && failedTasks.isEmpty) _failedOnly = false;
    final visibleTasks = _failedOnly ? failedTasks : tasks;
    final completed = tasks.where((t) => t.isCompleted).length;
    final retryableCount = _manager.retryableChapterCount;
    final showRetryArea =
        failedTasks.isNotEmpty ||
        _manager.hasRetryableTask ||
        retryableCount > 0;
    return Scaffold(
      backgroundColor: c.scaffoldBackground,
      appBar: AppBar(
        title: Text('下载管理', style: TextStyle(color: c.appBarForeground)),
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
        elevation: 0,
        actions: [
          if (_manager.hasRetryableTask)
            IconButton(
              tooltip: '一键重试全部失败章节',
              onPressed: _retryAllFailed,
              icon: Icon(Icons.restart_alt_rounded, color: c.appBarForeground),
            ),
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
          if (showRetryArea)
            _buildFailedFilterBar(
              c,
              tasks.length,
              failedTasks.length,
              retryableCount,
            ),
          Expanded(
            child: visibleTasks.isEmpty
                ? _buildEmpty(c, failedOnly: _failedOnly)
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                    itemCount: visibleTasks.length,
                    itemBuilder: (context, index) =>
                        _buildTaskCard(c, visibleTasks[index]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildThreadsBar(AppColorScheme c) {
    final threads = AppConfig().downloadThreads;
    final chapters = AppConfig().downloadChapterConcurrency;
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
                      '当前 $threads 线程 · 每本同时 $chapters 章 · 可同时下载 ${DownloadManager.maxConcurrentTasks} 个任务',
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

  Widget _buildFailedFilterBar(
    AppColorScheme c,
    int totalCount,
    int failedCount,
    int retryableCount,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _buildFilterTab(
                  c,
                  label: '全部任务',
                  count: totalCount,
                  selected: !_failedOnly,
                  onTap: () => setState(() => _failedOnly = false),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildFilterTab(
                  c,
                  label: '下载失败/异常',
                  count: failedCount,
                  selected: _failedOnly,
                  onTap: () => setState(() => _failedOnly = true),
                ),
              ),
            ],
          ),
          if (retryableCount > 0) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _retryAllFailed,
                icon: const Icon(Icons.restart_alt_rounded, size: 18),
                label: Text('一键重试全部失败章节（$retryableCount）'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: c.accent,
                  side: BorderSide(
                    color: c.accent.withValues(alpha: 0.55),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFilterTab(
    AppColorScheme c, {
    required String label,
    required int count,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Pressable(
      pressedScale: 0.98,
      enableHaptic: false,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: selected
              ? c.accent.withValues(alpha: 0.14)
              : c.cardBackground,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? c.accent : c.divider.withValues(alpha: 0.6),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: selected ? c.accent : c.primaryText,
                ),
              ),
            ),
            const SizedBox(width: 5),
            Text(
              '$count',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: selected ? c.accent : c.secondaryText,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmpty(AppColorScheme c, {bool failedOnly = false}) {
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
                failedOnly
                    ? Icons.task_alt_rounded
                    : Icons.download_done_rounded,
                size: 36,
                color: c.accent,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              failedOnly ? '暂无失败任务' : '暂无下载任务',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: c.primaryText,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              failedOnly
                  ? '所有下载任务都已完成。'
                  : '在漫画详情页下载公开章节后，任务会在后台继续运行。\n每本可设置同时下载 1~4 个章节，章节内再按线程数并行下载图片；\n可同时下载 ${DownloadManager.maxConcurrentTasks} 个任务，退出应用后下次进入可继续下载。',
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
    final failedChapters = task.failedChapterCount;
    final doneChapters = task.completedChapters;
    final totalChapters = task.totalChapters;
    final notDownloadedChapters = totalChapters > doneChapters
        ? totalChapters - doneChapters
        : 0;
    final downloadingChapters = task.chapters
        .where((chapter) => chapter.downloading)
        .length;
    final remainingChapters = task.remainingChaptersToDownload;
    final canRetryFailed =
        task.status == DownloadTaskStatus.completed && task.hasFailedChapters;
    final statusText = switch (task.status) {
      DownloadTaskStatus.downloading => task.statusMessage,
      DownloadTaskStatus.paused =>
        task.statusMessage == '正在取消…'
            ? '正在取消…'
            : (task.statusMessage.contains('网络')
                  ? task.statusMessage
                  : '已暂停'),
      DownloadTaskStatus.completed => completedHasWarning
          ? (failedChapters > 0
                ? '已完成（$failedChapters 章失败/异常）· 已加入书架'
                : '已完成（部分章节异常）· 已加入书架')
          : '已完成 · 已加入书架',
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
                      task.status == DownloadTaskStatus.failed ||
                      canRetryFailed)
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
                            canRetryFailed
                                ? '重试失败章节'
                                : (task.status == DownloadTaskStatus.failed
                                      ? '重试/继续'
                                      : '继续下载'),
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
                  : '共剩余 $remainingChapters 章 · 预计还需 ${_etaLabel(task.etaSeconds)}',
              style: TextStyle(fontSize: 12, color: c.secondaryText),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            '已下载 $doneChapters 章 · 未下载 $notDownloadedChapters 章'
            '${downloadingChapters > 0 ? '（正在下载 $downloadingChapters 章）' : ''}'
            ' · ${DownloadFormat.bytes(task.downloadedBytes)}'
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
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () {
                      setState(() {
                        if (!_expandedTaskIds.add(task.id)) {
                          _expandedTaskIds.remove(task.id);
                        }
                      });
                    },
                    icon: Icon(
                      _expandedTaskIds.contains(task.id)
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 18,
                    ),
                    label: Text(
                      _expandedTaskIds.contains(task.id)
                          ? '收起章节进度'
                          : '查看章节进度（${task.completedChapters}/${task.totalChapters}）',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                    style: TextButton.styleFrom(
                      foregroundColor: c.accent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      minimumSize: const Size(0, 30),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ),
              ),
              if (failedChapters > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: completedHasWarning || task.status == DownloadTaskStatus.failed
                        ? const Color(0xFFD98A1F).withValues(alpha: 0.12)
                        : const Color(0xFFD84A4A).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '$failedChapters 章异常',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFD98A1F),
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (_expandedTaskIds.contains(task.id))
            _buildChapterList(c, task),
          const SizedBox(height: 8),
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
              else if (task.status == DownloadTaskStatus.completed) ...[
                if (canRetryFailed) ...[
                  Expanded(
                    child: _actionButton(
                      c,
                      icon: Icons.refresh_rounded,
                      label: '重试失败章节',
                      onTap: () => _manager.resume(task.id),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: _actionButton(
                    c,
                    icon: Icons.menu_book_rounded,
                    label: canRetryFailed ? '书架漫画' : '查看书架漫画',
                    outlined: canRetryFailed,
                    onTap: () => _openComic(task),
                  ),
                ),
              ],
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

  String _etaLabel(int? seconds) {
    if (seconds == null) return '正在估算…';
    if (seconds <= 0) return '即将完成';
    return DownloadFormat.eta(seconds);
  }

  Widget _buildChapterList(AppColorScheme c, DownloadTask task) {
    if (task.chapters.isEmpty) return const SizedBox.shrink();
    final height = (task.chapters.length * 68.0).clamp(68.0, 320.0);
    return Container(
      margin: const EdgeInsets.only(top: 2, bottom: 6),
      decoration: BoxDecoration(
        color: c.scaffoldBackground.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.divider.withValues(alpha: 0.45)),
      ),
      child: SizedBox(
        height: height,
        child: ListView.separated(
          padding: EdgeInsets.zero,
          physics: const ClampingScrollPhysics(),
          itemCount: task.chapters.length,
          separatorBuilder: (context, index) => Divider(
            height: 1,
            indent: 10,
            endIndent: 10,
            color: c.divider.withValues(alpha: 0.35),
          ),
          itemBuilder: (context, index) =>
              _buildChapterRow(c, task, index, task.chapters[index]),
        ),
      ),
    );
  }

  Widget _buildChapterRow(
    AppColorScheme c,
    DownloadTask task,
    int index,
    DownloadChapterTask chapter,
  ) {
    final active = chapter.downloading;
    final errorText = chapter.error?.trim() ?? '';
    final canRetry =
        !active &&
        (chapter.incomplete ||
            errorText.isNotEmpty ||
            (!chapter.done &&
                (task.status == DownloadTaskStatus.completed ||
                    task.status == DownloadTaskStatus.failed)));
    final total = chapter.imageCount;
    final doneImages = chapter.downloadedImages;
    final countLabel = total > 0
        ? '$doneImages/$total 张'
        : (doneImages > 0 ? '$doneImages 张' : '');
    final Color color;
    final String statusLabel;
    if (active) {
      color = c.accent;
      statusLabel = '下载中${countLabel.isEmpty ? '' : ' · $countLabel'}';
    } else if (chapter.done && !chapter.incomplete) {
      color = const Color(0xFF1E9E6A);
      statusLabel = '已完成${countLabel.isEmpty ? '' : ' · $countLabel'}';
    } else if (chapter.done && chapter.incomplete) {
      color = const Color(0xFFD98A1F);
      statusLabel =
          '部分失败${countLabel.isEmpty ? '' : ' · $countLabel'}${errorText.isEmpty ? '' : ' · $errorText'}';
    } else if (errorText.isNotEmpty) {
      color = const Color(0xFFD84A4A);
      statusLabel = '失败 · $errorText';
    } else {
      color = c.secondaryText;
      statusLabel = task.status == DownloadTaskStatus.paused ? '已暂停' : '等待下载';
    }
    final double? progressValue;
    if (chapter.done && !chapter.incomplete) {
      progressValue = 1;
    } else if (total > 0) {
      progressValue = (doneImages / total).clamp(0.0, 1.0);
    } else if (active) {
      progressValue = null;
    } else {
      progressValue = 0;
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  chapter.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: c.primaryText,
                  ),
                ),
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: progressValue,
                    minHeight: 3,
                    backgroundColor: c.iconBackground,
                    color: color,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  statusLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: color,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          if (canRetry) ...[
            const SizedBox(width: 6),
            TextButton.icon(
              onPressed: () async {
                final ok = await _manager.retryChapter(task.id, chapter.id);
                if (!ok || !mounted) return;
                ScaffoldMessenger.of(context)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(
                    SnackBar(
                      duration: const Duration(seconds: 1),
                      content: Text('已开始重试：${chapter.title}'),
                    ),
                  );
              },
              icon: const Icon(Icons.refresh_rounded, size: 15),
              label: const Text('重试'),
              style: TextButton.styleFrom(
                foregroundColor: c.accent,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ],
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
