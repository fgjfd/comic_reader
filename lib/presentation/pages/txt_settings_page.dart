import 'package:flutter/material.dart';
import '../../core/models/comic_model.dart';
import '../../core/utils/app_config.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/txt_importer.dart';
import '../../core/themes/theme_controller.dart';

/// TXT 设置页：章节拆分方式（按段落/按行）与每章数量。
/// 修改后点击"重新拆分"，所有已导入的 TXT 按新配置重建章节。
class TxtSettingsPage extends StatefulWidget {
  const TxtSettingsPage({super.key});

  @override
  State<TxtSettingsPage> createState() => _TxtSettingsPageState();
}

class _TxtSettingsPageState extends State<TxtSettingsPage> {
  final AppConfig _appConfig = AppConfig();
  final ComicManager _comicManager = ComicManager();
  final ThemeController _themeController = ThemeController();

  late bool _splitByParagraph;
  late int _paragraphsPerChapter;
  late int _linesPerChapter;
  bool _resplitting = false;

  @override
  void initState() {
    super.initState();
    _splitByParagraph = _appConfig.txtSplitByParagraph;
    _paragraphsPerChapter = _appConfig.txtParagraphsPerChapter;
    _linesPerChapter = _appConfig.txtLinesPerChapter;
  }

  /// 按当前配置重新拆分所有 TXT
  Future<void> _resplitAll() async {
    setState(() {
      _resplitting = true;
    });
    var successCount = 0;
    var failCount = 0;
    try {
      final comics = List.of(_comicManager.comics);
      for (var i = 0; i < comics.length; i++) {
        final comic = comics[i];
        if (!comic.isTxt) continue;
        try {
          final newChapters = await TxtImporter.resplitChapters(comic);
          if (newChapters == null || newChapters.isEmpty) {
            failCount++;
            continue;
          }
          final newComic = Comic(
            comic.name,
            newChapters,
            originalChapterCount: newChapters.length,
            coverImagePath: comic.coverImagePath,
            type: comic.type,
          );
          _comicManager.comics[i] = newComic;
          successCount++;
        } catch (e) {
          debugPrint('重新拆分《${comic.name}》失败: $e');
          failCount++;
        }
      }
      await _comicManager.saveComics();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '重新拆分失败: $e',
              style: TextStyle(color: _themeController.colors.primaryText),
            ),
            backgroundColor: _themeController.colors.cardBackground,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _resplitting = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '重新拆分完成：成功 $successCount 本，失败 $failCount 本\n重新打开 TXT 阅读生效',
              style: TextStyle(color: _themeController.colors.primaryText),
            ),
            backgroundColor: _themeController.colors.cardBackground,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return Scaffold(
      appBar: AppBar(
        title: const Text('TXT 设置'),
        elevation: 0,
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
      ),
      body: Container(
        color: c.scaffoldBackground,
        child: ListView(
          padding: const EdgeInsets.all(0),
          children: [
            // 拆分方式
            Container(
              color: c.cardBackground,
              margin: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: Text(
                      '章节拆分方式',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: c.primaryText,
                      ),
                    ),
                  ),
                  RadioGroup<bool>(
                    groupValue: _splitByParagraph,
                    onChanged: (v) async {
                      setState(() {
                        _splitByParagraph = v!;
                      });
                      await _appConfig.setTxtSplitByParagraph(v!);
                    },
                    child: Column(
                      children: [
                  RadioListTile<bool>(
                    title: Text(
                      '按段落拆章',
                      style: TextStyle(color: c.primaryText),
                    ),
                    subtitle: Text(
                      '空行分隔的段落，每 N 段一章（推荐中文小说）',
                      style: TextStyle(color: c.secondaryText),
                    ),
                    value: true,
                  ),
                  RadioListTile<bool>(
                    title: Text('按行拆章', style: TextStyle(color: c.primaryText)),
                    subtitle: Text(
                      '每 N 行一章（适合段落不明显的文本）',
                      style: TextStyle(color: c.secondaryText),
                    ),
                    value: false,
                  ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // 每章数量
            Container(
              color: c.cardBackground,
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _splitByParagraph ? '每章段落数' : '每章行数',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: c.primaryText,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _splitByParagraph
                          ? '当前：每章 $_paragraphsPerChapter 段'
                          : '当前：每章 $_linesPerChapter 行',
                      style: TextStyle(fontSize: 13, color: c.secondaryText),
                    ),
                    if (_splitByParagraph)
                      Slider(
                        value: _paragraphsPerChapter.clamp(10, 500).toDouble(),
                        min: 10,
                        max: 500,
                        divisions: 49,
                        label: '$_paragraphsPerChapter 段',
                        activeColor: c.accent,
                        onChanged: (v) {
                          setState(() {
                            _paragraphsPerChapter = v.round();
                          });
                          _appConfig.setTxtParagraphsPerChapter(v.round());
                        },
                      )
                    else
                      Slider(
                        value: _linesPerChapter.clamp(50, 2000).toDouble(),
                        min: 50,
                        max: 2000,
                        divisions: 39,
                        label: '$_linesPerChapter 行',
                        activeColor: c.accent,
                        onChanged: (v) {
                          setState(() {
                            _linesPerChapter = v.round();
                          });
                          _appConfig.setTxtLinesPerChapter(v.round());
                        },
                      ),
                    Text(
                      '章越小定位越精确，但章节数量多；\n章越大章节少，但单章行数多',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
                    ),
                  ],
                ),
              ),
            ),
            // 重新拆分
            Container(
              color: c.cardBackground,
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '应用到已导入的 TXT',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: c.primaryText,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '修改拆分方式/数量后，点击下方按钮对所有已导入的 TXT 重新拆分章节。\n新导入的 TXT 自动使用当前设置。',
                      style: TextStyle(fontSize: 13, color: c.secondaryText),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _resplitting ? null : _resplitAll,
                        icon: _resplitting
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color:
                                      ThemeData.estimateBrightnessForColor(
                                            c.accent,
                                          ) ==
                                          Brightness.dark
                                      ? Colors.white
                                      : Colors.black87,
                                ),
                              )
                            : const Icon(Icons.refresh),
                        label: Text(_resplitting ? '正在重新拆分...' : '重新拆分全部 TXT'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
