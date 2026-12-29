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
  late int _comicDecodeQuality;
  late int _comicFilterQuality;
  late double _comicBrightness;
  late double _comicContrast;
  late double _comicSaturation;
  late bool _comicGrayscale;
  late bool _comicInvert;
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
    _comicDecodeQuality = _appConfig.comicDecodeQuality;
    _comicFilterQuality = _appConfig.comicFilterQuality;
    _comicBrightness = _appConfig.comicBrightness;
    _comicContrast = _appConfig.comicContrast;
    _comicSaturation = _appConfig.comicSaturation;
    _comicGrayscale = _appConfig.comicGrayscale;
    _comicInvert = _appConfig.comicInvert;
    _pdfPageMode = _appConfig.pdfPageMode;
    _pdfOversample = _appConfig.pdfOversample;
    _pdfTileHeight = _appConfig.pdfTileHeight;
    _pdfPreviewWidth = _appConfig.pdfPreviewWidth;
    _pdfRenderConcurrency = _appConfig.pdfRenderConcurrency;
  }

  String _brightnessLabel(double value) {
    final percent = (value * 100).round();
    return percent > 0 ? '+$percent%' : '$percent%';
  }

  String _percentLabel(double value) => '${(value * 100).round()}%';

  Widget _buildComicSlider({
    required String label,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required String display,
    required ValueChanged<double> onChanged,
  }) {
    final c = _themeController.colors;
    return Row(
      children: [
        SizedBox(
          width: 48,
          child: Text(label, style: TextStyle(color: c.primaryText)),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            label: display,
            activeColor: c.accent,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 52,
          child: Text(
            display,
            textAlign: TextAlign.end,
            style: TextStyle(color: c.secondaryText),
          ),
        ),
      ],
    );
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
                            '左右翻页（从左往右）',
                            style: TextStyle(color: c.primaryText),
                          ),
                          subtitle: Text(
                            '左右滑动翻页，适合国漫/韩漫等从左往右阅读；支持双指/双击缩放',
                            style: TextStyle(color: c.secondaryText),
                          ),
                          value: 1,
                        ),
                        RadioListTile<int>(
                          title: Text(
                            '左右翻页（从右往左）',
                            style: TextStyle(color: c.primaryText),
                          ),
                          subtitle: Text(
                            '左右滑动翻页，适合日漫/港漫等从右往左阅读；支持双指/双击缩放',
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
            // 漫画画质与增强
            Container(
              color: c.cardBackground,
              margin: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: Text(
                      '漫画画质与增强',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: c.primaryText,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Text(
                      '解码清晰度',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: c.primaryText,
                      ),
                    ),
                  ),
                  RadioGroup<int>(
                    groupValue: _comicDecodeQuality,
                    onChanged: (value) async {
                      setState(() {
                        _comicDecodeQuality = value!;
                      });
                      await _appConfig.setComicDecodeQuality(value!);
                    },
                    child: Column(
                      children: [
                        RadioListTile<int>(
                          title: Text(
                            '标准(1x)',
                            style: TextStyle(color: c.primaryText),
                          ),
                          subtitle: Text(
                            '默认，省内存',
                            style: TextStyle(color: c.secondaryText),
                          ),
                          value: 0,
                        ),
                        RadioListTile<int>(
                          title: Text(
                            '高清(1.5x)',
                            style: TextStyle(color: c.primaryText),
                          ),
                          subtitle: Text(
                            '细节更清晰，内存占用更高',
                            style: TextStyle(color: c.secondaryText),
                          ),
                          value: 1,
                        ),
                        RadioListTile<int>(
                          title: Text(
                            '超清(2x)',
                            style: TextStyle(color: c.primaryText),
                          ),
                          subtitle: Text(
                            '最大清晰度，占内存最高（建议大内存设备）',
                            style: TextStyle(color: c.secondaryText),
                          ),
                          value: 2,
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Text(
                      '滤镜质量',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: c.primaryText,
                      ),
                    ),
                  ),
                  RadioGroup<int>(
                    groupValue: _comicFilterQuality,
                    onChanged: (value) async {
                      setState(() {
                        _comicFilterQuality = value!;
                      });
                      await _appConfig.setComicFilterQuality(value!);
                    },
                    child: Column(
                      children: [
                        RadioListTile<int>(
                          title: Text(
                            '中等（流畅，默认）',
                            style: TextStyle(color: c.primaryText),
                          ),
                          value: 0,
                        ),
                        RadioListTile<int>(
                          title: Text(
                            '高（更细腻，略耗性能）',
                            style: TextStyle(color: c.primaryText),
                          ),
                          value: 1,
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 16),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      children: [
                        _buildComicSlider(
                          label: '亮度',
                          value: _comicBrightness,
                          min: -0.5,
                          max: 0.5,
                          divisions: 20,
                          display: _brightnessLabel(_comicBrightness),
                          onChanged: (v) {
                            setState(() {
                              _comicBrightness = v;
                            });
                            _appConfig.setComicBrightness(v);
                          },
                        ),
                        _buildComicSlider(
                          label: '对比度',
                          value: _comicContrast,
                          min: 0.5,
                          max: 1.5,
                          divisions: 20,
                          display: _percentLabel(_comicContrast),
                          onChanged: (v) {
                            setState(() {
                              _comicContrast = v;
                            });
                            _appConfig.setComicContrast(v);
                          },
                        ),
                        _buildComicSlider(
                          label: '饱和度',
                          value: _comicSaturation,
                          min: 0.0,
                          max: 2.0,
                          divisions: 20,
                          display: _percentLabel(_comicSaturation),
                          onChanged: (v) {
                            setState(() {
                              _comicSaturation = v;
                            });
                            _appConfig.setComicSaturation(v);
                          },
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 8),
                  SwitchListTile(
                    title: Text(
                      '黑白（灰度）',
                      style: TextStyle(fontSize: 15, color: c.primaryText),
                    ),
                    subtitle: Text(
                      '去除彩色，转为灰度画面',
                      style: TextStyle(color: c.secondaryText),
                    ),
                    value: _comicGrayscale,
                    activeThumbColor: c.accent,
                    onChanged: (value) async {
                      setState(() {
                        _comicGrayscale = value;
                      });
                      await _appConfig.setComicGrayscale(value);
                    },
                  ),
                  SwitchListTile(
                    title: Text(
                      '反色（负片/夜间）',
                      style: TextStyle(fontSize: 15, color: c.primaryText),
                    ),
                    subtitle: Text(
                      '颜色反转，夜间阅读更柔和',
                      style: TextStyle(color: c.secondaryText),
                    ),
                    value: _comicInvert,
                    activeThumbColor: c.accent,
                    onChanged: (value) async {
                      setState(() {
                        _comicInvert = value;
                      });
                      await _appConfig.setComicInvert(value);
                    },
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: TextButton(
                        onPressed: () async {
                          setState(() {
                            _comicBrightness = 0.0;
                            _comicContrast = 1.0;
                            _comicSaturation = 1.0;
                            _comicGrayscale = false;
                            _comicInvert = false;
                          });
                          await _appConfig.resetComicEnhancements();
                        },
                        child: Text(
                          '重置增强参数',
                          style: TextStyle(color: c.accent),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                    child: Text(
                      '色彩调整与滤镜适用于图片漫画（含固定版式 EPUB 漫画）；\n解码清晰度与滤镜质量将在下次打开漫画阅读器时生效（重新进入阅读页即可）。',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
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
