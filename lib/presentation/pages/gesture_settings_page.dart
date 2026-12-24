import 'package:flutter/material.dart';
import '../../core/utils/app_config.dart';
import '../../core/themes/theme_controller.dart';

/// 手势灵敏度页：切章速度 / 导航切换阻力 / 负一页触发区
class GestureSettingsPage extends StatefulWidget {
  const GestureSettingsPage({super.key});

  @override
  State<GestureSettingsPage> createState() => _GestureSettingsPageState();
}

class _GestureSettingsPageState extends State<GestureSettingsPage> {
  final AppConfig _appConfig = AppConfig();
  final ThemeController _themeController = ThemeController();

  late double _swipeChapterVelocity;
  late double _pageSwitchResistance;
  late double _panelTriggerZone;
  late double _panelSnapOpenMs;
  late double _panelSnapCloseMs;
  late double _scrollSpeedRatio;
  late double _scrollFlingMultiplier;
  late double _panelSnapThreshold;

  @override
  void initState() {
    super.initState();
    _swipeChapterVelocity = _appConfig.swipeChapterVelocity;
    _pageSwitchResistance = _appConfig.pageSwitchResistance;
    _panelTriggerZone = _appConfig.panelTriggerZone;
    _panelSnapOpenMs = _appConfig.panelSnapOpenMs;
    _panelSnapCloseMs = _appConfig.panelSnapCloseMs;
    _scrollSpeedRatio = _appConfig.scrollSpeedRatio;
    _scrollFlingMultiplier = _appConfig.scrollFlingMultiplier;
    _panelSnapThreshold = _appConfig.panelSnapThreshold;
  }

  Widget _buildSlider({
    required String title,
    required String subtitle,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required String label,
    required ValueChanged<double> onChanged,
  }) {
    final c = _themeController.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(title, style: TextStyle(color: c.primaryText)),
            Expanded(
              child: Slider(
                value: value.clamp(min, max),
                min: min,
                max: max,
                divisions: divisions,
                label: label,
                activeColor: c.accent,
                onChanged: onChanged,
              ),
            ),
            SizedBox(
              width: 44,
              child: Text(
                label,
                textAlign: TextAlign.end,
                style: TextStyle(color: c.secondaryText),
              ),
            ),
          ],
        ),
        Text(subtitle, style: TextStyle(fontSize: 12, color: c.secondaryText)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return Scaffold(
      appBar: AppBar(
        title: const Text('手势灵敏度'),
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
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildSlider(
                      title: '切章距离',
                      subtitle: '一次左滑/右滑的总距离达到该值才切章。快速小滑动不会误触',
                      value: _swipeChapterVelocity,
                      min: 100,
                      max: 500,
                      divisions: 8,
                      label: '${_swipeChapterVelocity.round()}',
                      onChanged: (v) {
                        setState(() => _swipeChapterVelocity = v);
                        _appConfig.setSwipeChapterVelocity(v);
                      },
                    ),
                    const Divider(height: 28),
                    _buildSlider(
                      title: '导航切换',
                      subtitle: '首页/历史/我的之间左右滑切换的阻力。越小滑动距离越长',
                      value: _pageSwitchResistance,
                      min: 0.05,
                      max: 1.0,
                      divisions: 19,
                      label: '${(_pageSwitchResistance * 100).round()}%',
                      onChanged: (v) {
                        setState(() => _pageSwitchResistance = v);
                        _appConfig.setPageSwitchResistance(v);
                      },
                    ),
                    const Divider(height: 28),
                    _buildSlider(
                      title: '负一页',
                      subtitle: '负一页右滑触发区占屏宽比例。越大越容易拉出',
                      value: _panelTriggerZone,
                      min: 0.2,
                      max: 1.0,
                      divisions: 8,
                      label: '${(_panelTriggerZone * 100).round()}%',
                      onChanged: (v) {
                        setState(() => _panelTriggerZone = v);
                        _appConfig.setPanelTriggerZone(v);
                      },
                    ),
                    const Divider(height: 28),
                    _buildSlider(
                      title: '拉出回弹',
                      subtitle: '负一页拉出后松手吸附到位的动画时长（毫秒）',
                      value: _panelSnapOpenMs,
                      min: 80,
                      max: 500,
                      divisions: 21,
                      label: '${_panelSnapOpenMs.round()}ms',
                      onChanged: (v) {
                        setState(() => _panelSnapOpenMs = v);
                        _appConfig.setPanelSnapOpenMs(v);
                      },
                    ),
                    const Divider(height: 28),
                    _buildSlider(
                      title: '放回回弹',
                      subtitle: '负一页放回时收起的动画时长（毫秒）。越小越干脆',
                      value: _panelSnapCloseMs,
                      min: 80,
                      max: 500,
                      divisions: 21,
                      label: '${_panelSnapCloseMs.round()}ms',
                      onChanged: (v) {
                        setState(() => _panelSnapCloseMs = v);
                        _appConfig.setPanelSnapCloseMs(v);
                      },
                    ),
                    const Divider(height: 28),
                    _buildSlider(
                      title: '吸附阈值',
                      subtitle: '拉出多少比例松手才算打开。越大越要拉到位，越小越容易打开',
                      value: _panelSnapThreshold,
                      min: 0.3,
                      max: 0.7,
                      divisions: 8,
                      label: '${(_panelSnapThreshold * 100).round()}%',
                      onChanged: (v) {
                        setState(() => _panelSnapThreshold = v);
                        _appConfig.setPanelSnapThreshold(v);
                      },
                    ),
                    const Divider(height: 28),
                    Text(
                      '阅读滚动',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: c.primaryText,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '漫画/PDF/EPUB/TXT 竖向滚动手感，立即生效',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
                    ),
                    const SizedBox(height: 8),
                    _buildSlider(
                      title: '滚动速度',
                      subtitle: '手指滑动一点，内容移动多少。越大越灵敏',
                      value: _scrollSpeedRatio,
                      min: 0.1,
                      max: 2.0,
                      divisions: 19,
                      label: '${_scrollSpeedRatio.toStringAsFixed(1)}x',
                      onChanged: (v) {
                        setState(() => _scrollSpeedRatio = v);
                        _appConfig.setScrollSpeedRatio(v);
                      },
                    ),
                    const Divider(height: 28),
                    _buildSlider(
                      title: '惯性滑行',
                      subtitle: '松手后内容继续滑动的距离。调到最低可显著增加阻力',
                      value: _scrollFlingMultiplier,
                      min: 0.5,
                      max: 1.5,
                      divisions: 20,
                      label: '${_scrollFlingMultiplier.toStringAsFixed(1)}x',
                      onChanged: (v) {
                        setState(() => _scrollFlingMultiplier = v);
                        _appConfig.setScrollFlingMultiplier(v);
                      },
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
