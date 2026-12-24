import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/utils/app_config.dart';
import '../../core/themes/theme_controller.dart';

/// 注册自定义字体到 Flutter 引擎（用文件路径作 family 标识）
///
/// [path] 为字体文件绝对路径，注册后可被 fontFamily: 'font_$path' 引用。
/// 应用启动时对所有已导入字体调用一次。
Future<void> registerImportedFont(String path) async {
  try {
    if (!File(path).existsSync()) return;
    final loader = FontLoader('font_$path')
      ..addFont(
        Future.value(ByteData.view((await File(path).readAsBytes()).buffer)),
      );
    await loader.load();
  } catch (e) {
    debugPrint('注册字体失败: $e');
  }
}

/// 字体设置对话框（主题字体 / 电子书字体 / 字号 / 行距 / 导入自定义字体）
///
/// 供"我的"页偏好与设置页共同使用。
class FontSettingsDialog extends StatefulWidget {
  const FontSettingsDialog({super.key});

  @override
  State<FontSettingsDialog> createState() => _FontSettingsDialogState();
}

class _FontSettingsDialogState extends State<FontSettingsDialog> {
  final AppConfig appConfig = AppConfig();
  final ThemeController _themeController = ThemeController();

  /// 内置字体族选项（null = 跟随系统默认）
  static const List<({String label, String? family})> _builtinChoices = [
    (label: '系统默认', family: null),
    (label: '衬线 (serif)', family: 'serif'),
    (label: '无衬线 (sans-serif)', family: 'sans-serif'),
    (label: '等宽 (monospace)', family: 'monospace'),
  ];

  /// 内置 + 已导入的自定义字体（自定义字体用文件路径作 family 标识）
  List<({String label, String? family})> get _fontChoices => [
    ..._builtinChoices,
    for (final path in appConfig.importedFonts)
      (label: _fontDisplayName(path), family: 'font_$path'),
  ];

  String _fontDisplayName(String path) {
    final name = path.split(Platform.pathSeparator).last;
    return '自定义: $name';
  }

  /// 导入字体文件：复制到应用字体目录并注册
  Future<void> _importFont() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['ttf', 'otf'],
        allowMultiple: false,
      );
      if (result == null || result.files.isEmpty) return;
      final sourcePath = result.files.single.path;
      if (sourcePath == null) return;

      // 复制到应用文档目录 fonts/ 下，避免原文件被移动后失效
      final appDir = await getApplicationDocumentsDirectory();
      final fontsDir = Directory(
        '${appDir.path}${Platform.pathSeparator}fonts',
      );
      if (!fontsDir.existsSync()) {
        fontsDir.createSync(recursive: true);
      }
      final fileName = sourcePath.split(Platform.pathSeparator).last;
      final targetPath = '${fontsDir.path}${Platform.pathSeparator}$fileName';
      if (File(targetPath).existsSync()) {
        File(targetPath).deleteSync();
      }
      await File(sourcePath).copy(targetPath);

      await appConfig.addImportedFont(targetPath);
      await _registerFont(targetPath);

      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已导入字体: $fileName',
            style: TextStyle(color: _themeController.colors.primaryText),
          ),
          backgroundColor: _themeController.colors.cardBackground,
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '导入字体失败: $e',
            style: TextStyle(color: _themeController.colors.primaryText),
          ),
          backgroundColor: _themeController.colors.cardBackground,
        ),
      );
    }
  }

  /// 用 FontLoader 注册自定义字体，使其可被 fontFamily 引用
  Future<void> _registerFont(String path) async {
    await registerImportedFont(path);
  }

  /// 移除自定义字体
  Future<void> _removeFont(String path) async {
    try {
      await appConfig.removeImportedFont(path);
      if (File(path).existsSync()) {
        File(path).deleteSync();
      }
      if (!mounted) return;
      setState(() {});
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '移除字体失败: $e',
            style: TextStyle(color: _themeController.colors.primaryText),
          ),
          backgroundColor: _themeController.colors.cardBackground,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return AlertDialog(
      title: const Text('字体设置'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 主题字体大小（全局 UI 文字缩放）
            Text(
              '主题字体大小',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: c.primaryText,
              ),
            ),
            Row(
              children: [
                Text('小', style: TextStyle(color: c.secondaryText)),
                Expanded(
                  child: Slider(
                    value: appConfig.themeFontScale.clamp(0.85, 1.3),
                    min: 0.85,
                    max: 1.3,
                    divisions: 9,
                    label: '${(appConfig.themeFontScale * 100).round()}%',
                    activeColor: c.accent,
                    onChanged: (v) {
                      // 拖动中只更新内存，不刷新全局（避免每帧重建整个 App）
                      appConfig.setThemeFontScale(v);
                      setState(() {});
                    },
                    // 松手后才应用全局缩放
                    onChangeEnd: (v) {
                      _themeController.refresh();
                    },
                  ),
                ),
                Text('大', style: TextStyle(color: c.secondaryText)),
                SizedBox(
                  width: 40,
                  child: Text(
                    '${(appConfig.themeFontScale * 100).round()}%',
                    textAlign: TextAlign.end,
                    style: TextStyle(color: c.secondaryText),
                  ),
                ),
              ],
            ),
            const Divider(),
            // 主题字体
            Text(
              '主题字体',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: c.primaryText,
              ),
            ),
            RadioGroup<String?>(
              groupValue: appConfig.themeFontFamily,
              onChanged: (value) async {
                setState(() {});
                await appConfig.setThemeFontFamily(value);
                await _themeController.refresh();
              },
              child: Column(
                children: [
                  for (final choice in _fontChoices)
                    RadioListTile<String?>(
                      title: Text(
                        choice.label,
                        style: TextStyle(color: c.primaryText),
                      ),
                      value: choice.family,
                    ),
                ],
              ),
            ),
            const Divider(),
            // 电子书字体
            Text(
              '电子书字体',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: c.primaryText,
              ),
            ),
            RadioGroup<String?>(
              groupValue: appConfig.epubFontFamily,
              onChanged: (value) async {
                setState(() {});
                await appConfig.setEpubFontFamily(value);
              },
              child: Column(
                children: [
                  for (final choice in _fontChoices)
                    RadioListTile<String?>(
                      title: Text(
                        choice.label,
                        style: TextStyle(color: c.primaryText),
                      ),
                      value: choice.family,
                    ),
                ],
              ),
            ),
            const Divider(),
            // 电子书字号
            Row(
              children: [
                Text('字号', style: TextStyle(color: c.primaryText)),
                Expanded(
                  child: Slider(
                    value: appConfig.epubFontSize.clamp(14.0, 26.0),
                    min: 14,
                    max: 26,
                    divisions: 12,
                    label: '${appConfig.epubFontSize.round()}',
                    onChanged: (v) async {
                      setState(() {});
                      await appConfig.setEpubFontSize(v);
                    },
                  ),
                ),
                SizedBox(
                  width: 40,
                  child: Text(
                    '${appConfig.epubFontSize.round()}',
                    textAlign: TextAlign.end,
                    style: TextStyle(color: c.secondaryText),
                  ),
                ),
              ],
            ),
            // 电子书行距
            Row(
              children: [
                Text('行距', style: TextStyle(color: c.primaryText)),
                Expanded(
                  child: Slider(
                    value: appConfig.epubLineHeight.clamp(1.2, 2.5),
                    min: 1.2,
                    max: 2.5,
                    divisions: 13,
                    label: appConfig.epubLineHeight.toStringAsFixed(1),
                    onChanged: (v) async {
                      setState(() {});
                      await appConfig.setEpubLineHeight(v);
                    },
                  ),
                ),
                SizedBox(
                  width: 40,
                  child: Text(
                    appConfig.epubLineHeight.toStringAsFixed(1),
                    textAlign: TextAlign.end,
                    style: TextStyle(color: c.secondaryText),
                  ),
                ),
              ],
            ),
            const Divider(),
            // 自定义字体管理
            Text(
              '自定义字体',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: c.primaryText,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '支持导入 .ttf / .otf 字体文件',
              style: TextStyle(fontSize: 12, color: c.secondaryText),
            ),
            const SizedBox(height: 8),
            for (final path in appConfig.importedFonts)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.font_download, color: c.iconColor),
                title: Text(
                  path.split(Platform.pathSeparator).last,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: c.primaryText),
                ),
                trailing: IconButton(
                  icon: Icon(Icons.delete_outline, color: c.secondaryText),
                  tooltip: '移除字体',
                  onPressed: () => _removeFont(path),
                ),
              ),
            TextButton.icon(
              onPressed: _importFont,
              icon: Icon(Icons.add, color: c.accent),
              label: Text('导入字体', style: TextStyle(color: c.accent)),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
