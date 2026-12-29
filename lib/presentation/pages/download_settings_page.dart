import 'package:flutter/material.dart';

import '../../core/themes/app_colors.dart';
import '../../core/themes/theme_controller.dart';
import '../../core/utils/app_config.dart';
import '../../core/utils/download_manager.dart';
import '../widgets/pressable.dart';

/// 下载设置：选择多线程下载的并发线程数（默认双线程）
class DownloadSettingsPage extends StatefulWidget {
  const DownloadSettingsPage({super.key});

  @override
  State<DownloadSettingsPage> createState() => _DownloadSettingsPageState();
}

class _DownloadSettingsPageState extends State<DownloadSettingsPage> {
  static const List<int> _options = [1, 2, 3, 4];

  final AppConfig _config = AppConfig();
  final ThemeController _themeController = ThemeController();
  late int _threads;
  late int _chapters;
  late bool _skipFailedChapters;

  @override
  void initState() {
    super.initState();
    _threads = _config.downloadThreads.clamp(1, 4);
    _chapters = _config.downloadChapterConcurrency.clamp(1, 4);
    _skipFailedChapters = _config.skipFailedChapters;
    _themeController.addListener(_onThemeChanged);
  }

  @override
  void dispose() {
    _themeController.removeListener(_onThemeChanged);
    super.dispose();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _select(int value) async {
    if (_threads == value) return;
    setState(() => _threads = value);
    await _config.setDownloadThreads(value);
    // 正在下载时：先暂停当前任务，当前请求收尾后立即按新线程数继续
    final switching = DownloadManager.instance.applyThreadChange();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            switching
                ? '已切换为 ${_label(value)}，正在下载的任务暂停后按新线程数继续'
                : '已切换为 ${_label(value)}',
          ),
        ),
      );
  }

  Future<void> _selectChapters(int value) async {
    if (_chapters == value) return;
    setState(() => _chapters = value);
    await _config.setDownloadChapterConcurrency(value);
    // 切换并发章节数后，当前任务暂停并在当前章节收尾后按新并行数继续
    final switching = DownloadManager.instance.applyThreadChange();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            switching
                ? '已设置为每本同时下载 $value 个章节，正在下载的任务暂停后按新设置继续'
                : '已设置为每本同时下载 $value 个章节',
          ),
        ),
      );
  }

  Future<void> _toggleSkipFailed(bool value) async {
    setState(() => _skipFailedChapters = value);
    await _config.setSkipFailedChapters(value);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            value
                ? '已开启：失败章节将跳过，继续下载其余新章节'
                : '已关闭：恢复下载时会同时重试失败章节',
          ),
        ),
      );
  }

  static String _chapterLabel(int value) {
    return switch (value) {
      1 => '1 个章节（逐章）',
      2 => '2 个章节（默认）',
      3 => '3 个章节',
      4 => '4 个章节（最大）',
      _ => '$value 个章节',
    };
  }

  static String _chapterHint(int value) {
    return switch (value) {
      1 => '一次只下 1 章，最稳定，占用带宽最少',
      2 => '推荐默认，速度与稳定平衡',
      3 => '同时推进 3 章，适合网络较好时',
      4 => '最快，同时推进 4 章，部分站点可能限速',
      _ => '最多 4 个章节',
    };
  }

  static IconData _chapterIcon(int value) {
    return switch (value) {
      1 => Icons.looks_one_outlined,
      2 => Icons.looks_two_outlined,
      3 => Icons.looks_3_outlined,
      _ => Icons.looks_4_outlined,
    };
  }

  static String _label(int value) {
    return switch (value) {
      1 => '单线程',
      2 => '双线程（默认）',
      3 => '3 线程',
      4 => '4 线程（最大）',
      _ => '$value 线程',
    };
  }

  static String _hint(int value) {
    return switch (value) {
      1 => '最稳定，占用带宽最少',
      2 => '推荐默认，速度与稳定平衡',
      3 => '稍微加快下载',
      4 => '最大线程数，适合网络较好时使用',
      _ => '最大 4 线程',
    };
  }

  static IconData _icon(int value) {
    if (value <= 1) return Icons.looks_one_outlined;
    if (value == 2) return Icons.looks_two_outlined;
    if (value <= 4) return Icons.speed_rounded;
    return Icons.bolt_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return Scaffold(
      backgroundColor: c.scaffoldBackground,
      appBar: AppBar(
        title: Text('下载设置', style: TextStyle(color: c.appBarForeground)),
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 95),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: c.cardBackground,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: c.divider.withValues(alpha: 0.6)),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: c.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(
                    Icons.downloading_rounded,
                    color: c.accent,
                    size: 23,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '下载加速',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: c.primaryText,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '每本同时下载 $_chapters 个章节，每章可同时下载 $_threads 张图片（章节最多 4 个 / 线程最多 4）。默认 2 章 × 2 线程，设置越高越快，但部分站点可能限速。',
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.45,
                          color: c.secondaryText,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text(
            '线程数（最多 4 线程）',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: c.primaryText,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            '切换后正在下载的任务会先暂停，随后按新线程数立即继续（已下载图片自动跳过）',
            style: TextStyle(fontSize: 12, color: c.secondaryText),
          ),
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: c.cardBackground,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: c.divider.withValues(alpha: 0.55)),
            ),
            child: Column(
              children: [
                for (var i = 0; i < _options.length; i++) ...[
                  _buildOption(c, _options[i]),
                  if (i != _options.length - 1)
                    Divider(
                      height: 1,
                      indent: 64,
                      color: c.divider.withValues(alpha: 0.45),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text(
            '同时下载章节数（1~4）',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: c.primaryText,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            '控制一本书同时下载几个章节；章节内的图片再按上面的线程数并行下载',
            style: TextStyle(fontSize: 12, color: c.secondaryText),
          ),
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: c.cardBackground,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: c.divider.withValues(alpha: 0.55)),
            ),
            child: Column(
              children: [
                for (var i = 0; i < _options.length; i++) ...[
                  _buildChapterOption(c, _options[i]),
                  if (i != _options.length - 1)
                    Divider(
                      height: 1,
                      indent: 64,
                      color: c.divider.withValues(alpha: 0.45),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          Container(
            decoration: BoxDecoration(
              color: c.cardBackground,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: c.divider.withValues(alpha: 0.55)),
            ),
            child: SwitchListTile(
              title: Text(
                '跳过失败章节继续下载',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: c.primaryText,
                ),
              ),
              subtitle: Text(
                '章节失败后不再自动重试，直接继续下载剩余新章节；'
                '之后仍可单独重试该章节或使用「一键重试」',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: c.secondaryText,
                ),
              ),
              value: _skipFailedChapters,
              activeThumbColor: c.scaffoldBackground,
              activeTrackColor: c.accent,
              onChanged: _toggleSkipFailed,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '说明：每个任务最多同时下载 4 个章节，章节内再按所选线程数并行下载图片；只加速公开章节下载，不会绕过站点限流或付费章节。下载中切换设置会暂停进行中的任务并按新设置续传，若频繁超时可降低线程数或章节数。',
            style: TextStyle(fontSize: 12, height: 1.5, color: c.secondaryText),
          ),
        ],
      ),
    );
  }

  Widget _buildOption(AppColorScheme c, int value) {
    return _buildChoiceRow(
      c,
      selected: _threads == value,
      icon: _icon(value),
      label: _label(value),
      hint: _hint(value),
      onTap: () => _select(value),
    );
  }

  Widget _buildChapterOption(AppColorScheme c, int value) {
    return _buildChoiceRow(
      c,
      selected: _chapters == value,
      icon: _chapterIcon(value),
      label: _chapterLabel(value),
      hint: _chapterHint(value),
      onTap: () => _selectChapters(value),
    );
  }

  Widget _buildChoiceRow(
    AppColorScheme c, {
    required bool selected,
    required IconData icon,
    required String label,
    required String hint,
    required VoidCallback onTap,
  }) {
    return Pressable(
      pressedScale: 0.99,
      enableHaptic: false,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: selected ? c.accent : c.iconBackground,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(
                icon,
                size: 20,
                color: selected ? c.scaffoldBackground : c.iconColor,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? c.accent : c.primaryText,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    hint,
                    style: TextStyle(fontSize: 12, color: c.secondaryText),
                  ),
                ],
              ),
            ),
            Icon(
              selected ? Icons.check_circle_rounded : Icons.circle_outlined,
              size: 21,
              color: selected ? c.accent : c.divider,
            ),
          ],
        ),
      ),
    );
  }
}
