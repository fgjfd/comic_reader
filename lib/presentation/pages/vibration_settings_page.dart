import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/themes/app_colors.dart';
import '../../core/themes/theme_controller.dart';
import '../../core/utils/app_config.dart';
import '../../core/utils/haptics.dart';
import '../widgets/pressable.dart';

/// 偏好 → 震动：总开关、震动样式（不同节奏/波形）、强度调节与测试
class VibrationSettingsPage extends StatefulWidget {
  const VibrationSettingsPage({super.key});

  @override
  State<VibrationSettingsPage> createState() => _VibrationSettingsPageState();
}

class _VibrationSettingsPageState extends State<VibrationSettingsPage> {
  final AppConfig _config = AppConfig();
  final ThemeController _themeController = ThemeController();

  late bool _enabled;
  late AppVibrationStyle _style;
  late int _strength;

  @override
  void initState() {
    super.initState();
    _enabled = _config.clickHapticsEnabled;
    _style = _config.vibrationStyle;
    _strength = _config.vibrationStrength.clamp(1, 5);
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

  Future<void> _setEnabled(bool value) async {
    setState(() => _enabled = value);
    await _config.setClickHapticsEnabled(value);
    if (value) {
      unawaited(AppHaptics.preview());
    }
  }

  Future<void> _setStyle(AppVibrationStyle style) async {
    if (style == _style) return;
    setState(() => _style = style);
    await _config.setVibrationStyle(style);
    if (_enabled) unawaited(AppHaptics.preview());
  }

  Future<void> _setStrength(int value) async {
    final next = value.clamp(1, 5);
    if (next == _strength) return;
    setState(() => _strength = next);
    await _config.setVibrationStrength(next);
  }

  Future<void> _testVibration() async {
    if (!_enabled) return;
    await AppHaptics.preview();
  }

  static IconData _iconFor(AppVibrationStyle style) {
    return switch (style) {
      AppVibrationStyle.system => Icons.tune_rounded,
      AppVibrationStyle.light => Icons.touch_app_outlined,
      AppVibrationStyle.crisp => Icons.bolt_rounded,
      AppVibrationStyle.soft => Icons.waves_rounded,
      AppVibrationStyle.strong => Icons.graphic_eq_rounded,
      AppVibrationStyle.doubleTap => Icons.vibration_rounded,
    };
  }

  static String _strengthLabel(int value) {
    return switch (value) {
      1 => '很轻',
      2 => '轻',
      3 => '适中',
      4 => '强',
      _ => '很强',
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return Scaffold(
      backgroundColor: c.scaffoldBackground,
      appBar: AppBar(
        title: Text('震动', style: TextStyle(color: c.appBarForeground)),
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          _buildSwitchCard(c),
          const SizedBox(height: 18),
          _buildSectionTitle(c, '震动样式', '点击、切页、切章时使用的触感节奏'),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              mainAxisExtent: 106,
            ),
            itemCount: AppVibrationStyle.values.length,
            itemBuilder: (context, index) {
              final style = AppVibrationStyle.values[index];
              return _buildStyleCard(c, style);
            },
          ),
          const SizedBox(height: 20),
          _buildSectionTitle(
            c,
            '震动强度',
            _style == AppVibrationStyle.system
                ? '当前为系统默认样式，自定义样式会应用此强度'
                : '数值越大，震动幅度越明显',
          ),
          const SizedBox(height: 8),
          _buildStrengthCard(c),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _enabled ? _testVibration : null,
            icon: const Icon(Icons.vibration_rounded, size: 19),
            label: Text(
              _enabled ? '测试震动' : '开启点击震动后可测试',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '实际震感会因手机马达与系统触感设置略有差异；系统默认样式由系统决定强度，自定义样式使用上方强度与节奏。',
            style: TextStyle(fontSize: 12, height: 1.5, color: c.secondaryText),
          ),
        ],
      ),
    );
  }

  Widget _buildSwitchCard(AppColorScheme c) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
      decoration: BoxDecoration(
        color: c.cardBackground,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.divider.withValues(alpha: 0.6)),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: c.accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(
              Icons.vibration_rounded,
              color: _enabled ? c.accent : c.secondaryText,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '点击震动',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: c.primaryText,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '按钮点击、切页、切章时的触感反馈',
                  style: TextStyle(fontSize: 12.5, color: c.secondaryText),
                ),
              ],
            ),
          ),
          Switch(
            value: _enabled,
            onChanged: _setEnabled,
            activeThumbColor: c.accent,
          ),
        ],
      ),
    );
  }

  Widget _buildSectionTitle(AppColorScheme c, String title, String subtitle) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: c.primaryText,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: TextStyle(fontSize: 12, color: c.secondaryText),
        ),
      ],
    );
  }

  Widget _buildStyleCard(AppColorScheme c, AppVibrationStyle style) {
    final selected = style == _style;
    return Pressable(
      pressedScale: 0.97,
      enableHaptic: false,
      onTap: () => _setStyle(style),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        padding: const EdgeInsets.fromLTRB(12, 11, 10, 10),
        decoration: BoxDecoration(
          color: selected
              ? c.accent.withValues(alpha: 0.12)
              : c.cardBackground,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? c.accent.withValues(alpha: 0.65)
                : c.divider.withValues(alpha: 0.55),
            width: selected ? 1.4 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: selected
                        ? c.accent
                        : c.iconBackground,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(
                    _iconFor(style),
                    size: 17,
                    color: selected ? c.scaffoldBackground : c.iconColor,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    style.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: selected ? c.accent : c.primaryText,
                    ),
                  ),
                ),
                if (selected)
                  Icon(Icons.check_circle_rounded, size: 17, color: c.accent),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: Text(
                style.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.35,
                  color: c.secondaryText,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStrengthCard(AppColorScheme c) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
      decoration: BoxDecoration(
        color: c.cardBackground,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.divider.withValues(alpha: 0.6)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '强度',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: c.primaryText,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: c.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$_strength / 5 · ${_strengthLabel(_strength)}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: c.accent,
                  ),
                ),
              ),
            ],
          ),
          Slider(
            value: _strength.toDouble(),
            min: 1,
            max: 5,
            divisions: 4,
            label: _strengthLabel(_strength),
            onChanged: (value) => _setStrength(value.round()),
            onChangeEnd: (_) {
              if (_enabled) unawaited(AppHaptics.preview());
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (var i = 1; i <= 5; i++)
                  Text(
                    _strengthLabel(i),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: i == _strength ? FontWeight.w700 : FontWeight.w400,
                      color: i == _strength ? c.accent : c.secondaryText,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
