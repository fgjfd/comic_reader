import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_skill/flutter_skill.dart';
import 'package:pdfrx/pdfrx.dart';
import 'core/services/update_service.dart';
import 'core/sources/source_registry.dart';
import 'core/utils/download_manager.dart';
import 'core/themes/app_colors.dart';
import 'core/themes/theme_controller.dart';
import 'core/utils/app_config.dart';
import 'core/utils/online_reading_manager.dart';
import 'core/utils/reading_duration.dart';
import 'presentation/pages/home_page.dart';
import 'presentation/pages/history_page.dart';
import 'presentation/pages/profile_page.dart';
import 'presentation/widgets/font_settings_dialog.dart';
import 'presentation/widgets/pressable.dart';
import 'presentation/widgets/update_dialog.dart';
import 'core/utils/haptics.dart';

/// 全局主题控制器单例
final ThemeController _themeController = ThemeController();

/// 应用程序入口点
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 初始化 flutter-skill（debug 模式下支持 AI 自动化测试）
  if (kDebugMode) FlutterSkillBinding.ensureInitialized();
  // 初始化 pdfrx（PDF 阅读/导入前必须完成 native 库初始化）
  await pdfrxFlutterInitialize();
  // 启动时从本地加载上次保存的主题
  // 启动时从本地加载上次保存的主题（await，避免首帧闪默认主题）
  await _themeController.load();
  // 注册已导入的自定义字体（ttf/otf），使字体设置中的选项生效
  final config = AppConfig();
  await config.load();
  for (final path in config.importedFonts) {
    await registerImportedFont(path);
  }
  // 加载内置站点脚本 + 用户导入的站点脚本（软件与站点规则分离）
  await SourceRegistry.ensureLoaded();
  // 加载在线阅读历史/收藏
  await OnlineReadingManager.instance.init();
  // 恢复后台下载队列（上次退出时未完成的任务会自动继续，已下载图片跳过）
  await DownloadManager.instance.init();
  runApp(const MyApp());
}

/// 应用程序根组件
class MyApp extends StatelessWidget {
  /// 构造函数
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _themeController,
      builder: (context, _) {
        return MaterialApp(
          title: '鲸阅',
          debugShowCheckedModeBanner: false,
          theme: _themeController.toThemeData(), // 跟随全局主题
          // 全局主题字体大小：通过 MediaQuery.textScaler 缩放所有 UI 文字
          builder: (context, child) {
            final scale = _themeController.themeFontScale;
            return MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            );
          },
          home: const MainScreen(), // 应用程序首页
        );
      },
    );
  }
}

/// 主屏幕组件，包含底部导航栏
/// 高阻力翻页物理：左右滑动切换页面需要更大位移，减少误触（阻力约 2 倍）
class _HighResistancePagePhysics extends PageScrollPhysics {
  const _HighResistancePagePhysics({super.parent});

  @override
  _HighResistancePagePhysics applyTo(ScrollPhysics? ancestor) {
    return _HighResistancePagePhysics(parent: buildParent(ancestor));
  }

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    // 用户位移按系数缩放 → 阻力可调（偏好可调，越小滑动越费力）
    return super.applyPhysicsToUserOffset(position, offset) *
        AppConfig().pageSwitchResistance;
  }
}

/// 底部胶囊导航栏的单个目的地（图标 + 文字）
class _NavDestination {
  final IconData icon;
  final String label;

  const _NavDestination(this.icon, this.label);
}

const List<_NavDestination> _navDestinations = [
  _NavDestination(Icons.home_rounded, '首页'),
  _NavDestination(Icons.history_rounded, '历史'),
  _NavDestination(Icons.person_rounded, '我的'),
];

/// 悬浮胶囊导航栏高度 / 底部外边距
const double _navBarHeight = 64;
const double _navBarBottomMargin = 12;

class MainScreen extends StatefulWidget {
  /// 构造函数
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

/// 主屏幕状态管理
class _MainScreenState extends State<MainScreen> with WidgetsBindingObserver {
  /// 当前选中的导航项索引
  int _selectedIndex = 0;
  final ThemeController _themeController = ThemeController();

  /// 页面滑动控制器：支持左右滑动切换首页/历史/我的
  late final PageController _pageController = PageController();

  /// 页面下滚时隐藏导航栏（点击屏幕或上滚恢复）
  bool _navHidden = false;

  /// 导航栏是否可见：页面下滚时隐藏
  bool get _navVisible => !_navHidden;

  /// 滚动位移累计（滞回防抖）：向下累计 80px 隐藏、向上累计 40px 显示，
  /// 避免快速小幅度滑动或轻微抖动导致导航栏闪烁/回弹
  double _scrollAccum = 0;

  /// 打开软件即计阅读时长：app 活跃的起始时间
  DateTime? _appActiveSince;
  Timer? _readingTick;

  /// 结算当前活跃时长并写入统计（切后台 / 定时 / 退出时调用）
  void _flushReadingTime() {
    final since = _appActiveSince;
    if (since != null) {
      _appActiveSince = null;
      ReadingDurationService.add(DateTime.now().difference(since));
    }
  }

  /// 开始新一轮计时（打开软件 / 回到前台）
  void _startReadingTick() {
    _flushReadingTime();
    _appActiveSince = DateTime.now();
    // 每分钟结算一次，避免异常退出丢时长
    _readingTick?.cancel();
    _readingTick = Timer.periodic(const Duration(minutes: 1), (_) {
      _flushReadingTime();
      _startReadingTick();
    });
  }

  /// 页面滚动方向通知：delta > 0 向下滚动（隐藏），< 0 向上滚动（显示）
  void _onScrollDelta(double delta) {
    if (!mounted) return;
    _scrollAccum += delta;
    if (_scrollAccum >= 80) {
      _scrollAccum = 0;
      if (!_navHidden) setState(() => _navHidden = true);
    } else if (_scrollAccum <= -40) {
      _scrollAccum = 0;
      if (_navHidden) setState(() => _navHidden = false);
    }
  }

  /// 点击屏幕任意处 → 显示导航栏（若被下滚隐藏）
  void _onTapToShow() {
    if (_navHidden && mounted) {
      setState(() => _navHidden = false);
    }
  }

  /// 导航项对应的页面列表
  late final List<Widget> _pages = [
    HomePage(onScroll: _onScrollDelta),
    HistoryPage(onScroll: _onScrollDelta),
    ProfilePage(onScroll: _onScrollDelta),
  ];

  @override
  void initState() {
    super.initState();
    // 监听全局主题变化，切换主题时底部导航栏立即变色
    _themeController.addListener(_onThemeChanged);
    // 打开软件即开始计时阅读时长
    WidgetsBinding.instance.addObserver(this);
    _startReadingTick();
    _scheduleSilentUpdateCheck();
  }

  /// 启动后静默检查 GitHub Releases（命中 12 小时缓存，不阻塞首屏）
  void _scheduleSilentUpdateCheck() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) return;
      try {
        final result = await UpdateService.instance.checkForUpdate(
          force: false,
        );
        if (!mounted || !result.hasUpdate || result.release == null) return;
        await showUpdateDialog(context, result);
      } catch (_) {
        // 静默检查失败不打扰用户
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _flushReadingTime();
    _readingTick?.cancel();
    _themeController.removeListener(_onThemeChanged);
    _pageController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 切后台暂停计时，回前台继续（阅读时长 = 软件活跃时长）
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _flushReadingTime();
      _readingTick?.cancel();
    } else if (state == AppLifecycleState.resumed) {
      _startReadingTick();
    }
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  /// 导航项点击事件处理函数（带动画滑到对应页）
  void _onItemTapped(int index) {
    AppHaptics.selectionClick();
    setState(() {
      _selectedIndex = index; // 更新选中的导航项索引
    });
    // 点击导航项：瞬间切换（左右滑动仍保留滑动切换）
    _pageController.jumpToPage(index);
  }

  /// 胶囊导航栏单个条目：选中项带强调色浅底胶囊，未选中使用次要文字色
  Widget _buildNavItem(
    int index,
    AppColorScheme c, {
    required bool reduceMotion,
  }) {
    final selected = index == _selectedIndex;
    final destination = _navDestinations[index];
    final color = selected ? c.accent : c.secondaryText;
    return Pressable(
      onTap: () => _onItemTapped(index),
      pressedScale: 0.96,
      // 触觉反馈由 _onItemTapped 统一触发，避免重复
      enableHaptic: false,
      child: Semantics(
        button: true,
        selected: selected,
        child: AnimatedContainer(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: selected
                ? c.accent.withValues(alpha: 0.14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(destination.icon, size: 22, color: color),
              const SizedBox(height: 2),
              Text(
                destination.label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.1,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 悬浮胶囊底部导航栏
  Widget _buildNavBar(AppColorScheme c, {required bool reduceMotion}) {
    return Container(
      height: _navBarHeight,
      decoration: BoxDecoration(
        color: c.cardBackground.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: c.divider.withValues(alpha: 0.7), width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            children: [
              for (var i = 0; i < _navDestinations.length; i++)
                Expanded(
                  child: _buildNavItem(i, c, reduceMotion: reduceMotion),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    // 系统减少动态效果：导航显隐不做位移，直接切换
    final reduce = MediaQuery.of(context).disableAnimations;
    // 强 ease-out（cubic-bezier(0.23,1,0.32,1)）：进入/退出类动画快速响应
    final navAnim = reduce ? Duration.zero : const Duration(milliseconds: 220);
    final navCurve = reduce ? Curves.linear : const Cubic(0.23, 1, 0.32, 1);
    // 浮动导航栏高度（含底部外边距与安全区）：导航可见时内容底部留出该空间，隐藏时内容占满
    final navInset =
        _navBarHeight +
        _navBarBottomMargin +
        MediaQuery.of(context).padding.bottom;
    return Scaffold(
      body: Stack(
        children: [
          // 页面内容：导航可见时底部留白，隐藏时占满全屏
          AnimatedPadding(
            duration: navAnim,
            curve: navCurve,
            padding: EdgeInsets.only(bottom: _navVisible ? navInset : 0),
            child: Listener(
              onPointerDown: (_) => _onTapToShow(),
              child: PageView(
                controller: _pageController,
                physics: const _HighResistancePagePhysics(),
                onPageChanged: (index) {
                  setState(() {
                    _selectedIndex = index;
                    // 左右滑切换页面 → 导航恢复显示（仅上滑才隐藏）
                    _navHidden = false;
                    _scrollAccum = 0;
                  });
                },
                // RepaintBoundary：切换动画时只重绘动画层，避免整页重绘卡顿
                children: [
                  for (final page in _pages) RepaintBoundary(child: page),
                ],
              ),
            ),
          ),
          // 浮动胶囊底部导航栏（弹窗式覆盖，不占布局位）
          Align(
            alignment: Alignment.bottomCenter,
            child: IgnorePointer(
              ignoring: !_navVisible,
              child: AnimatedSlide(
                offset: _navVisible ? Offset.zero : const Offset(0, 1),
                duration: navAnim,
                curve: navCurve,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      16,
                      0,
                      16,
                      _navBarBottomMargin,
                    ),
                    child: _buildNavBar(c, reduceMotion: reduce),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
