import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/services/update_service.dart';
import '../../core/themes/theme_controller.dart';

/// 弹出更新对话框。
Future<void> showUpdateDialog(
  BuildContext context,
  UpdateCheckResult result,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => UpdateDialog(result: result),
  );
}

enum _UpdatePhase { idle, downloading, installing, permission, installed, error }

/// 发现新版本时的下载/安装对话框。
class UpdateDialog extends StatefulWidget {
  final UpdateCheckResult result;

  const UpdateDialog({super.key, required this.result});

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  final UpdateService _service = UpdateService.instance;
  final ThemeController _themeController = ThemeController();

  _UpdatePhase _phase = _UpdatePhase.idle;
  double? _progress;
  int _received = 0;
  int? _total;
  String? _errorMessage;
  File? _downloadedFile;

  UpdateRelease get _release => widget.result.release!;

  Future<void> _startUpdate() async {
    if (_phase == _UpdatePhase.downloading || _phase == _UpdatePhase.installing) {
      return;
    }
    final release = _release;
    final existing = _downloadedFile;
    try {
      File file;
      if (existing != null && existing.existsSync() && _phase == _UpdatePhase.permission) {
        file = existing;
      } else {
        setState(() {
          _phase = _UpdatePhase.downloading;
          _progress = 0;
          _received = 0;
          _total = release.apk?.size;
          _errorMessage = null;
        });
        file = await _service.downloadApk(
          release,
          onProgress: (received, total) {
            if (!mounted) return;
            setState(() {
              _received = received;
              _total = total ?? release.apk?.size;
              _progress = (_total != null && _total! > 0)
                  ? (received / _total!).clamp(0.0, 1.0)
                  : null;
            });
          },
        );
        _downloadedFile = file;
      }

      if (!mounted) return;
      setState(() {
        _phase = _UpdatePhase.installing;
      });
      final state = await _service.installApk(file);
      if (!mounted) return;
      setState(() {
        if (state == 'permission_required') {
          _phase = _UpdatePhase.permission;
        } else {
          _phase = _UpdatePhase.installed;
        }
      });
    } on UpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _errorMessage = '更新失败，请稍后重试';
      });
    }
  }

  Future<void> _skipVersion() async {
    await _service.skipVersion(_release.tagName);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _openReleasePage() async {
    final url = Uri.tryParse(_release.htmlUrl);
    if (url == null) return;
    try {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      // 忽略浏览器打开失败
    }
  }

  String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return '$bytes B';
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    final current = widget.result.currentDisplayVersion;
    final release = _release;
    final busy =
        _phase == _UpdatePhase.downloading || _phase == _UpdatePhase.installing;

    return PopScope(
      canPop: !busy,
      child: AlertDialog(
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
          width: 340,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '当前版本 v$current',
                  style: TextStyle(fontSize: 12, color: c.secondaryText),
                ),
                const SizedBox(height: 12),
                if (release.notes.isNotEmpty) ...[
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
                      style: TextStyle(fontSize: 13, height: 1.5, color: c.primaryText),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (release.apk != null)
                  Text(
                    '安装包：${release.apk!.name}'
                    '${release.apk!.size != null ? '（${_formatBytes(release.apk!.size!)}）' : ''}',
                    style: TextStyle(fontSize: 12, color: c.secondaryText),
                  )
                else
                  Text(
                    '该版本暂未提供安卓安装包，可在浏览器中打开 Release 页面下载。',
                    style: TextStyle(fontSize: 12, color: c.secondaryText),
                  ),
                const SizedBox(height: 12),
                if (busy || _phase == _UpdatePhase.permission) ...[
                  if (_phase == _UpdatePhase.downloading) ...[
                    LinearProgressIndicator(
                      value: _progress,
                      color: c.accent,
                      backgroundColor: c.divider,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _total != null && _total! > 0
                          ? '正在下载 ${((_progress ?? 0) * 100).round()}%'
                                '（${_formatBytes(_received)} / ${_formatBytes(_total!)}）'
                          : '正在下载 ${_formatBytes(_received)}',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
                    ),
                  ] else if (_phase == _UpdatePhase.installing) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    Text(
                      '安装包校验完成，正在调起系统安装器...',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
                    ),
                  ] else ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: c.scaffoldBackground,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '请在系统设置中允许“鲸阅”安装未知应用，返回后点击“继续安装”。',
                        style: TextStyle(fontSize: 13, color: c.primaryText),
                      ),
                    ),
                  ],
                ],
                if (_phase == _UpdatePhase.installed) ...[
                  Text(
                    '已调起系统安装器，请按系统提示完成更新。',
                    style: TextStyle(fontSize: 13, color: c.accent),
                  ),
                ],
                if (_phase == _UpdatePhase.error && _errorMessage != null) ...[
                  Text(
                    _errorMessage!,
                    style: TextStyle(fontSize: 13, color: Colors.red.shade400),
                  ),
                ],
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _openReleasePage,
                    child: const Text('在浏览器中打开 Release 页面'),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (_phase == _UpdatePhase.idle) ...[
            TextButton(
              onPressed: _skipVersion,
              child: Text('跳过此版本', style: TextStyle(color: c.secondaryText)),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text('稍后', style: TextStyle(color: c.secondaryText)),
            ),
            FilledButton(
              onPressed: release.apk == null ? null : _startUpdate,
              style: FilledButton.styleFrom(backgroundColor: c.accent),
              child: const Text('立即更新'),
            ),
          ] else if (_phase == _UpdatePhase.permission) ...[
            FilledButton(
              onPressed: _startUpdate,
              style: FilledButton.styleFrom(backgroundColor: c.accent),
              child: const Text('继续安装'),
            ),
          ] else if (_phase == _UpdatePhase.error) ...[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text('关闭', style: TextStyle(color: c.secondaryText)),
            ),
            FilledButton(
              onPressed: _startUpdate,
              style: FilledButton.styleFrom(backgroundColor: c.accent),
              child: const Text('重试'),
            ),
          ] else if (_phase == _UpdatePhase.installed) ...[
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              style: FilledButton.styleFrom(backgroundColor: c.accent),
              child: const Text('完成'),
            ),
          ],
        ],
      ),
    );
  }
}
