import 'package:flutter/material.dart';
import '../../core/utils/app_config.dart';
import '../../core/themes/theme_controller.dart';

/// 手势灵敏度页：切章速度 / 导航切换阻力 / 阅读滚动手感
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
  late double _scrollSpeedRatio;
  late double _scrollFlingMultiplier;
  late double _scrollFriction;

  @override
  void initState() {
    super.initState();
    _swipeChapterVelocity = _appConfig.swipeChapterVelocity;
    _pageSwitchResistance = _appConfig.pageSwitchResistance;
    _scrollSpeedRatio = _appConfig.scrollSpeedRatio;
    _scrollFlingMultiplier = _appConfig.scrollFlingMultiplier;
    _scrollFriction = _appConfig.scrollFriction;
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
                      '漫画（含在线源）/PDF/EPUB/TXT 竖向滚动手感，立即生效',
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
                      subtitle: '松手后继续滑行的强度；默认 0.85x 跟手且不会一路滑到底',
                      value: _scrollFlingMultiplier,
                      min: 0.5,
                      max: 1.5,
                      divisions: 20,
                      label: '${_scrollFlingMultiplier.toStringAsFixed(2)}x',
                      onChanged: (v) {
                        setState(() => _scrollFlingMultiplier = v);
                        _appConfig.setScrollFlingMultiplier(v);
                      },
                    ),
                    const Divider(height: 24),
                    _buildSlider(
                      title: '滑行阻尼',
                      subtitle: '数值越大松手后停止越快；默认 0.020（参考主流阅读器）',
                      value: _scrollFriction,
                      min: 0.012,
                      max: 0.035,
                      divisions: 23,
                      label: _scrollFriction.toStringAsFixed(3),
                      onChanged: (v) {
                        setState(() => _scrollFriction = v);
                        _appConfig.setScrollFriction(v);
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
