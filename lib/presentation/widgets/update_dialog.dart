import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_links.dart';
import '../../core/services/update_service.dart';
import '../../core/themes/theme_controller.dart';

/// 弹出更新提醒对话框（仅提醒并通过外部链接下载，不在应用内下载）。
Future<void> showUpdateDialog(BuildContext context, UpdateCheckResult result) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => UpdateDialog(result: result),
  );
}

/// 发现新版本时的提醒对话框：提供夸克网盘（推荐）与 GitHub 两个链接。
class UpdateDialog extends StatefulWidget {
  final UpdateCheckResult result;

  const UpdateDialog({super.key, required this.result});

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  final UpdateService _service = UpdateService.instance;
  final ThemeController _themeController = ThemeController();

  String? _linkError;

  UpdateRelease get _release => widget.result.release!;

  Future<void> _openLink(String url, String label) async {
    final uri = Uri.tryParse(url);
    if (uri == null) {
      setState(() => _linkError = '链接无效');
      return;
    }
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!mounted) return;
      setState(() {
        _linkError = ok ? null : '无法打开$label，请稍后重试';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _linkError = '无法打开$label，请稍后重试');
    }
  }

  Future<void> _skipVersion() async {
    await _service.skipVersion(_release.tagName);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    final current = widget.result.currentDisplayVersion;
    final release = _release;
    final hasQuarkLink = kQuarkDownloadUrl.trim().isNotEmpty;

    return AlertDialog(
      backgroundColor: c.cardBackground,
      surfaceTintColor: Colors.transparent,
      title: Row(
        children: [
          Icon(Icons.system_update_alt, color: c.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '发现新版本 v${release.version}',
              style: TextStyle(fontSize: 18, color: c.primaryText),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '当前版本 v$current',
                style: TextStyle(fontSize: 12, color: c.secondaryText),
              ),
              if (release.notes.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  '更新内容',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: c.primaryText,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: c.scaffoldBackground,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    release.notes,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color: c.primaryText,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: c.accent.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: c.accent.withValues(alpha: 0.25),
                    width: 1,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.cloud_outlined, size: 18, color: c.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '由于 GitHub 下载速度受网络影响，推荐使用夸克网盘下载更新包。',
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.45,
                          color: c.primaryText,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (hasQuarkLink)
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => _openLink(kQuarkDownloadUrl, '夸克网盘'),
                    style: FilledButton.styleFrom(
                      backgroundColor: c.accent,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.cloud_download_outlined, size: 20),
                    label: const Text(
                      '夸克网盘下载（推荐）',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              if (hasQuarkLink) const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () =>
                      _openLink(release.htmlUrl, 'GitHub Release 页面'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: c.primaryText,
                    side: BorderSide(color: c.divider, width: 1),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('GitHub 下载'),
                ),
              ),
              if (_linkError != null) ...[
                const SizedBox(height: 8),
                Text(
                  _linkError!,
                  style: TextStyle(fontSize: 12, color: Colors.red.shade400),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _skipVersion,
          child: Text('跳过此版本', style: TextStyle(color: c.secondaryText)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('稍后', style: TextStyle(color: c.secondaryText)),
        ),
      ],
    );
  }
}
