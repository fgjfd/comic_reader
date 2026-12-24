import 'package:flutter/material.dart';
import '../../core/themes/app_colors.dart';
import '../../core/themes/theme_controller.dart';

/// 主题颜色设置页
///
/// 列出全部主题，每项左侧显示迷你色板预览（背景/强调色/主文字/次要文字），
/// 右侧显示强调色圆点；当前主题高亮描边。点击即切换。
class ThemeSettingsPage extends StatefulWidget {
  const ThemeSettingsPage({super.key});

  @override
  State<ThemeSettingsPage> createState() => _ThemeSettingsPageState();
}

class _ThemeSettingsPageState extends State<ThemeSettingsPage> {
  final ThemeController _themeController = ThemeController();
  AppThemeMode _themeMode = AppThemeMode.light;

  @override
  void initState() {
    super.initState();
    _themeMode = _themeController.mode;
    _themeController.addListener(_onThemeChanged);
  }

  @override
  void dispose() {
    _themeController.removeListener(_onThemeChanged);
    super.dispose();
  }

  void _onThemeChanged() {
    if (!mounted) return;
    setState(() => _themeMode = _themeController.mode);
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return Scaffold(
      appBar: AppBar(
        title: const Text('主题颜色'),
        elevation: 0,
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
      ),
      body: Container(
        color: c.scaffoldBackground,
        child: ListView.separated(
          padding: const EdgeInsets.all(12),
          itemCount: AppThemeMode.values.length,
          separatorBuilder: (context, index) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final mode = AppThemeMode.values[index];
            final scheme = AppColorScheme.forMode(mode);
            final selected = mode == _themeMode;
            return GestureDetector(
              onTap: () => _themeController.setMode(mode),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: c.cardBackground,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: selected ? scheme.accent : c.divider,
                    width: selected ? 2 : 1,
                  ),
                ),
                child: Row(
                  children: [
                    // 迷你色板预览（模拟卡片：强调色条 + 主文字 + 次要文字）
                    Container(
                      width: 64,
                      height: 46,
                      decoration: BoxDecoration(
                        color: scheme.scaffoldBackground,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: scheme.divider, width: 1),
                      ),
                      padding: const EdgeInsets.all(5),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 30,
                            height: 8,
                            decoration: BoxDecoration(
                              color: scheme.accent,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Container(
                            width: 40,
                            height: 6,
                            decoration: BoxDecoration(
                              color: scheme.primaryText,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Container(
                            width: 24,
                            height: 6,
                            decoration: BoxDecoration(
                              color: scheme.secondaryText,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            AppColorScheme.displayName(mode),
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: c.primaryText,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _hex(scheme.accent),
                            style: TextStyle(
                              fontSize: 11,
                              color: c.secondaryText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    // 强调色圆点 + 选中勾
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: scheme.accent,
                        shape: BoxShape.circle,
                      ),
                      child: selected
                          ? const Icon(
                              Icons.check,
                              size: 15,
                              color: Colors.white,
                            )
                          : null,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  static String _hex(Color color) {
    final v = color.toARGB32() & 0xFFFFFF;
    return '#${v.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }
}
