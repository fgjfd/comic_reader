import 'package:flutter/material.dart';
import '../../core/utils/app_config.dart';
import '../../core/themes/theme_controller.dart';

/// 阅读偏好页：滑动切换章节 + PDF 翻页模式 + PDF 渲染参数
class ReadingPreferencesPage extends StatefulWidget {
  const ReadingPreferencesPage({super.key});

  @override
  State<ReadingPreferencesPage> createState() => _ReadingPreferencesPageState();
}

class _ReadingPreferencesPageState extends State<ReadingPreferencesPage> {
  final AppConfig _appConfig = AppConfig();
  final ThemeController _themeController = ThemeController();

  late bool _swipeChapterSwitch;
  late int _comicReadingMode;
  late int _pdfPageMode;
  late double _pdfOversample;
  late int _pdfTileHeight;
  late double _pdfPreviewWidth;
  late int _pdfRenderConcurrency;

  @override
  void initState() {
    super.initState();
    _swipeChapterSwitch = _appConfig.swipeChapterSwitch;
    _comicReadingMode = _appConfig.comicReadingMode;
    _pdfPageMode = _appConfig.pdfPageMode;
    _pdfOversample = _appConfig.pdfOversample;
    _pdfTileHeight = _appConfig.pdfTileHeight;
    _pdfPreviewWidth = _appConfig.pdfPreviewWidth;
    _pdfRenderConcurrency = _appConfig.pdfRenderConcurrency;
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return Scaffold(
      appBar: AppBar(
        title: const Text('阅读偏好'),
        elevation: 0,
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
      ),
      body: Container(
        color: c.scaffoldBackground,
        child: ListView(
          padding: const EdgeInsets.all(0),
          children: [
            // 滑动切换章节
            Container(
              color: c.cardBackground,
              margin: const EdgeInsets.only(bottom: 10),
              child: SwitchListTile(
                title: Text(
                  '滑动切换章节',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: c.primaryText,
                  ),
                ),
                subtitle: Text(
                  '阅读时屏幕内左滑上一章、右滑下一章\n（漫画 / 电子书 / PDF / TXT 均适用）',
                  style: TextStyle(color: c.secondaryText),
                ),
                value: _swipeChapterSwitch,
                activeColor: c.accent,
                onChanged: (value) async {
                  setState(() {
                    _swipeChapterSwitch = value;
                  });
                  await _appConfig.setSwipeChapterSwitch(value);
                },
              ),
            ),
            // 漫画阅读模式
            Container(
              color: c.cardBackground,
              margin: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: Text(
                      '漫画阅读模式',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: c.primaryText,
                      ),
                    ),
                  ),
                  RadioGroup<int>(
                    groupValue: _comicReadingMode,
                    onChanged: (value) async {
                      setState(() {
                        _comicReadingMode = value!;
                      });
                      await _appConfig.setComicReadingMode(value!);
                    },
                    child: Column(
                      children: [
                        RadioListTile<int>(
                          title: Text(
                            '竖向连续滚动',
                            style: TextStyle(color: c.primaryText),
                          ),
                          subtitle: Text(
                            '上下滑动连续阅读（默认）',
                            style: TextStyle(color: c.secondaryText),
                          ),
                          value: 0,
                        ),
                        RadioListTile<int>(
                          title: Text(
                            '横向翻页（左翻）',
                            style: TextStyle(color: c.primaryText),
                          ),
                          subtitle: Text(
                            '左右翻页，双指/双击缩放；东/西式从左往右阅读',
                            style: TextStyle(color: c.secondaryText),
                          ),
                          value: 1,
                        ),
                        RadioListTile<int>(
                          title: Text(
                            '横向翻页（右翻）',
                            style: TextStyle(color: c.primaryText),
                          ),
                          subtitle: Text(
                            '适合日漫/港漫的从右往左阅读；双指/双击缩放',
                            style: TextStyle(color: c.secondaryText),
                          ),
                          value: 2,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // PDF 翻页模式
            Container(
              color: c.cardBackground,
              margin: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: Text(
                      'PDF 翻页模式',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: c.primaryText,
                      ),
                    ),
                  ),
                  RadioGroup<int>(
                    groupValue: _pdfPageMode,
                    onChanged: (value) async {
                      setState(() {
                        _pdfPageMode = value!;
                      });
                      await _appConfig.setPdfPageMode(value!);
                    },
                    child: Column(
                      children: [
                  RadioListTile<int>(
                    title: Text(
                      '滑动连续滚动',
                      style: TextStyle(color: c.primaryText),
                    ),
                    subtitle: Text(
                      '整章竖向无缝滚动阅读（需缓存，默认）',
                      style: TextStyle(color: c.secondaryText),
                    ),
                    value: 0,
                  ),
                  RadioListTile<int>(
                    title: Text('点击翻页', style: TextStyle(color: c.primaryText)),
                    subtitle: Text(
                      '保留底部上一章/下一章按钮，逐页点击阅读',
                      style: TextStyle(color: c.secondaryText),
                    ),
                    value: 1,
                  ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // PDF 渲染参数
            Container(
              color: c.cardBackground,
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'PDF 渲染',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: c.primaryText,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '调节长页 PDF 的清晰度与流畅度，\n重新打开 PDF 后生效',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
                    ),
                    const SizedBox(height: 8),
                    // 超采样倍率
                    Row(
                      children: [
                        Text('清晰度', style: TextStyle(color: c.primaryText)),
                        Expanded(
                          child: Slider(
                            value: _pdfOversample.clamp(0.8, 2.0),
                            min: 0.8,
                            max: 2.0,
                            divisions: 12,
                            label: '${_pdfOversample.toStringAsFixed(2)}x',
                            activeColor: c.accent,
                            onChanged: (v) {
                              setState(() {
                                _pdfOversample = v;
                              });
                              _appConfig.setPdfOversample(v);
                            },
                          ),
                        ),
                        SizedBox(
                          width: 48,
                          child: Text(
                            '${_pdfOversample.toStringAsFixed(2)}x',
                            textAlign: TextAlign.end,
                            style: TextStyle(color: c.secondaryText),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      '渲染像素 = 屏幕像素 × 倍率。\n1.0 = 1:1 清晰；调大更清晰但更慢更耗内存；调小更流畅',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
                    ),
                    const Divider(height: 24),
                    // 分块高度
                    Text('分块高度', style: TextStyle(color: c.primaryText)),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [2048, 4096, 8192].map((v) {
                        final selected = _pdfTileHeight == v;
                        return GestureDetector(
                          onTap: () {
                            setState(() {
                              _pdfTileHeight = v;
                            });
                            _appConfig.setPdfTileHeight(v);
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: selected
                                  ? c.accent.withValues(alpha: 0.15)
                                  : c.iconBackground,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: selected ? c.accent : c.divider,
                                width: 1,
                              ),
                            ),
                            child: Text(
                              '$v px',
                              style: TextStyle(
                                fontSize: 13,
                                color: selected ? c.accent : c.primaryText,
                                fontWeight: selected
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    Text(
                      '仅影响超高页面（高度超过块高才分块）。\n块越小首屏越快，块越大拼接越少',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
                    ),
                    const Divider(height: 24),
                    // 并发渲染数
                    Text('并发渲染', style: TextStyle(color: c.primaryText)),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [1, 2, 3, 4].map((v) {
                        final selected = _pdfRenderConcurrency == v;
                        return GestureDetector(
                          onTap: () {
                            setState(() {
                              _pdfRenderConcurrency = v;
                            });
                            _appConfig.setPdfRenderConcurrency(v);
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: selected
                                  ? c.accent.withValues(alpha: 0.15)
                                  : c.iconBackground,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: selected ? c.accent : c.divider,
                                width: 1,
                              ),
                            ),
                            child: Text(
                              '$v 块',
                              style: TextStyle(
                                fontSize: 13,
                                color: selected ? c.accent : c.primaryText,
                                fontWeight: selected
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    Text(
                      '同时渲染几块。\n越大滚动越流畅，但 CPU/内存尖峰越高，低端机可能反向变卡',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
                    ),
                    const Divider(height: 24),
                    // 预览宽度
                    Row(
                      children: [
                        Text('预览清晰度', style: TextStyle(color: c.primaryText)),
                        Expanded(
                          child: Slider(
                            value: _pdfPreviewWidth.clamp(240, 960),
                            min: 240,
                            max: 960,
                            divisions: 12,
                            label: '${_pdfPreviewWidth.round()}',
                            activeColor: c.accent,
                            onChanged: (v) {
                              setState(() {
                                _pdfPreviewWidth = v;
                              });
                              _appConfig.setPdfPreviewWidth(v);
                            },
                          ),
                        ),
                        SizedBox(
                          width: 40,
                          child: Text(
                            '${_pdfPreviewWidth.round()}',
                            textAlign: TextAlign.end,
                            style: TextStyle(color: c.secondaryText),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      '滚动时先显示的整页预览宽度。\n越大滚动时画面越清晰，首屏等待稍长',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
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
