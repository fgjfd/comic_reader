import 'package:flutter/material.dart';

/// 应用主题模式枚举
///
/// 在此处新增主题后，请同步在 [AppColorScheme.forMode] 中添加对应配色
enum AppThemeMode {
  /// 默认白（主流浅色：参考 Mihon/Kotatsu/Material 3 蓝种子配色）
  light,

  /// 夜间黑（Material 3 紫色基线深色）
  dark,

  /// 豆沙绿（护眼阅读）
  eyeCare,

  /// 淡黄色（柔和暖色）
  lightYellow,

  /// 羊皮纸（Kindle 风格暖色护眼）
  sepia,

  /// 深蓝夜间（Tokyo Night）
  blueDark,

  /// 猫猫粉彩（Catppuccin Mocha）
  catppuccin,

  /// 极地蓝（Nord）
  nord,

  /// 原子深色（One Dark）
  oneDark,

  /// 日晒（Solarized）
  solarized,

  /// 复古木刻（Gruvbox）
  gruvbox,

  /// 德古拉紫（Dracula）
  dracula,

  /// 天空蓝（Material 3 蓝）
  m3Blue,

  /// 靛蓝（Material 3 靛蓝）
  m3Indigo,

  /// 青碧（Material 3 青）
  m3Teal,

  /// 暖橙（Material 3 橙）
  m3Orange,

  /// 樱粉（Material 3 粉）
  m3Pink,

  /// 森绿（Material 3 绿）
  m3Green,

  /// 雾灰蓝（Material 3 蓝灰）
  m3BlueGrey,

  /// 极简灰（Vanilla Neutral）
  vanilla,

  /// GitHub 风格（Primer）
  github,
}

/// 应用配色方案
///
/// 集中定义应用中各位置使用的颜色。
/// 想调整某个位置的颜色，直接修改 [forMode] 中对应主题的字段即可。
class AppColorScheme {
  /// 主背景（页面底色）
  final Color scaffoldBackground;

  /// 卡片 / 列表项背景
  final Color cardBackground;

  /// 顶部 AppBar 背景
  final Color appBarBackground;

  /// 顶部 AppBar 文字 / 图标颜色
  final Color appBarForeground;

  /// 主文字颜色
  final Color primaryText;

  /// 次要文字颜色（副标题、说明等）
  final Color secondaryText;

  /// 分割线颜色
  final Color divider;

  /// 圆形图标按钮的背景
  final Color iconBackground;

  /// 图标颜色
  final Color iconColor;

  /// 漫画阅读页浮动标题栏背景
  final Color comicReaderTopBar;

  /// 漫画阅读页背景
  final Color comicReaderBackground;

  /// 漫画阅读页章节分隔条背景
  final Color chapterHeaderBackground;

  /// 漫画阅读页章节分隔条文字
  final Color chapterHeaderText;

  /// 强调色（按钮、进度条等）
  final Color accent;

  /// 主按钮颜色（新建书架层等实心按钮，随主题明显变化）
  final Color primaryButton;

  const AppColorScheme({
    required this.scaffoldBackground,
    required this.cardBackground,
    required this.appBarBackground,
    required this.appBarForeground,
    required this.primaryText,
    required this.secondaryText,
    required this.divider,
    required this.iconBackground,
    required this.iconColor,
    required this.comicReaderTopBar,
    required this.comicReaderBackground,
    required this.chapterHeaderBackground,
    required this.chapterHeaderText,
    required this.accent,
    required this.primaryButton,
  });

  /// 根据主题模式返回对应配色方案
  ///
  /// 新增主题时在这里加一个 case 即可
  static AppColorScheme forMode(AppThemeMode mode) {
    switch (mode) {
      case AppThemeMode.light:
        // 主流默认浅色：近白中性底 + 蓝色强调色
        // 参考 Mihon (#FEFBFF + #0058CA)、Kotatsu Totoro (#F9F9FF + #3C6090)、
        // Suwayomi (#FFFFFF + #5B74EF)，默认阅读页使用纯白底
        return const AppColorScheme(
          scaffoldBackground: Color(0xFFFEFBFF),
          cardBackground: Color(0xFFF7F2FA),
          appBarBackground: Color(0xFFFEFBFF),
          appBarForeground: Color(0xFF1B1B1F),
          primaryText: Color(0xFF1B1B1F),
          secondaryText: Color(0xFF44464F),
          divider: Color(0xFFCAC4D0),
          iconBackground: Color(0xFFF3EDF7),
          iconColor: Color(0xFF44464F),
          comicReaderTopBar: Color.fromARGB(153, 254, 251, 255),
          comicReaderBackground: Color(0xFFFFFFFF),
          chapterHeaderBackground: Color(0xFFE6E0E9),
          chapterHeaderText: Color(0xFF1B1B1F),
          accent: Color(0xFF0058CA),
          primaryButton: Color(0xFF0058CA),
        );
      case AppThemeMode.dark:
        // Material 3 紫色基线深色：带紫调近黑底 + 亮紫强调色，夜间柔和不刺眼
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF141218),
          cardBackground: Color(0xFF211F26),
          appBarBackground: Color(0xFF141218),
          appBarForeground: Color(0xFFE6E0E9),
          primaryText: Color(0xFFE6E0E9),
          secondaryText: Color(0xFFCAC4D0),
          divider: Color(0xFF49454F),
          iconBackground: Color(0xFF2B2930),
          iconColor: Color(0xFFCAC4D0),
          comicReaderTopBar: Color.fromARGB(153, 20, 18, 24),
          comicReaderBackground: Color(0xFF141218),
          chapterHeaderBackground: Color(0xFF49454F),
          chapterHeaderText: Color(0xFFE6E0E9),
          accent: Color(0xFFD0BCFF),
          primaryButton: Color(0xFF4F378B),
        );
      case AppThemeMode.eyeCare:
        return const AppColorScheme(
          scaffoldBackground: Color(0xFFD9E9DA),
          cardBackground: Color(0xFFE6F0E6),
          appBarBackground: Color(0xFFE6F0E6),
          appBarForeground: Color(0xFF4F6251),
          primaryText: Color(0xFF4F6251),
          secondaryText: Color(0xFF7E927F),
          divider: Color(0xFFC5D8C6),
          iconBackground: Color(0xFFC5D8C6),
          iconColor: Color(0xFF7E927F),
          comicReaderTopBar: Color.fromARGB(153, 212, 201, 160),
          comicReaderBackground: Color(0xFFD9E9DA),
          chapterHeaderBackground: Color(0xFFBEDAC2),
          chapterHeaderText: Color(0xFF3F5241),
          accent: Color(0xFF6B9B78),
          primaryButton: Color(0xFFC9DCCB),
        );
      case AppThemeMode.lightYellow:
        // 暖黄护眼（米黄纸感）：提高文字对比度，避免浅色字看不清
        return const AppColorScheme(
          scaffoldBackground: Color(0xFFFBF4E4),
          cardBackground: Color(0xFFFFFBF0),
          appBarBackground: Color(0xFFFFFBF0),
          appBarForeground: Color(0xFF3F3427),
          primaryText: Color(0xFF332B20),
          secondaryText: Color(0xFF6B5E4C),
          divider: Color(0xFFE5D8BF),
          iconBackground: Color(0xFFEFE4CE),
          iconColor: Color(0xFF6B5E4C),
          comicReaderTopBar: Color.fromARGB(153, 251, 244, 228),
          comicReaderBackground: Color(0xFFFBF4E4),
          chapterHeaderBackground: Color(0xFFE9DCC3),
          chapterHeaderText: Color(0xFF3F3427),
          accent: Color(0xFF7A4E22),
          primaryButton: Color(0xFF7A4E22),
        );
      case AppThemeMode.sepia:
        // 羊皮纸（Kindle Sepia 风格）：底 #FBF0D9 + 深棕字 #3F3323，长时间阅读柔和
        return const AppColorScheme(
          scaffoldBackground: Color(0xFFFBF0D9),
          cardBackground: Color(0xFFFFF7E8),
          appBarBackground: Color(0xFFFFF7E8),
          appBarForeground: Color(0xFF3F3323),
          primaryText: Color(0xFF3F3323),
          secondaryText: Color(0xFF6B5A45),
          divider: Color(0xFFE4D3B4),
          iconBackground: Color(0xFFF1E2C6),
          iconColor: Color(0xFF6B5A45),
          comicReaderTopBar: Color.fromARGB(153, 251, 240, 217),
          comicReaderBackground: Color(0xFFFBF0D9),
          chapterHeaderBackground: Color(0xFFEBD9BA),
          chapterHeaderText: Color(0xFF3F3323),
          accent: Color(0xFF7A4E22),
          primaryButton: Color(0xFF7A4E22),
        );
      case AppThemeMode.blueDark:
        // Tokyo Night Night：低饱和蓝黑底 + 亮蓝紫强调色，科技感夜间阅读
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF1A1B26),
          cardBackground: Color(0xFF16161E),
          appBarBackground: Color(0xFF1A1B26),
          appBarForeground: Color(0xFFC0CAF5),
          primaryText: Color(0xFFC0CAF5),
          secondaryText: Color(0xFF737AA2),
          divider: Color(0xFF292E42),
          iconBackground: Color(0xFF292E42),
          iconColor: Color(0xFF737AA2),
          comicReaderTopBar: Color.fromARGB(153, 26, 27, 38),
          comicReaderBackground: Color(0xFF16161E),
          chapterHeaderBackground: Color(0xFF292E42),
          chapterHeaderText: Color(0xFFC0CAF5),
          accent: Color(0xFF7AA2F7),
          primaryButton: Color(0xFF3B4261),
        );
      case AppThemeMode.catppuccin:
        // Catppuccin Mocha：柔和粉彩深色，社区最流行
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF1E1E2E),
          cardBackground: Color(0xFF181825),
          appBarBackground: Color(0xFF181825),
          appBarForeground: Color(0xFFCDD6F4),
          primaryText: Color(0xFFCDD6F4),
          secondaryText: Color(0xFFA6ADC8),
          divider: Color(0xFF313244),
          iconBackground: Color(0xFF313244),
          iconColor: Color(0xFFBAC2DE),
          comicReaderTopBar: Color.fromARGB(153, 30, 30, 46),
          comicReaderBackground: Color(0xFF11111B),
          chapterHeaderBackground: Color(0xFF11111B),
          chapterHeaderText: Color(0xFFCDD6F4),
          accent: Color(0xFFCBA6F7),
          primaryButton: Color(0xFFCBA6F7),
        );
      case AppThemeMode.nord:
        // Nord：极地冰川色系，冷峻克制
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF2E3440),
          cardBackground: Color(0xFF3B4252),
          appBarBackground: Color(0xFF3B4252),
          appBarForeground: Color(0xFFECEFF4),
          primaryText: Color(0xFFECEFF4),
          secondaryText: Color(0xFFD8DEE9),
          divider: Color(0xFF434C5E),
          iconBackground: Color(0xFF434C5E),
          iconColor: Color(0xFFD8DEE9),
          comicReaderTopBar: Color.fromARGB(153, 46, 52, 64),
          comicReaderBackground: Color(0xFF242933),
          chapterHeaderBackground: Color(0xFF434C5E),
          chapterHeaderText: Color(0xFFECEFF4),
          accent: Color(0xFF88C0D0),
          primaryButton: Color(0xFF88C0D0),
        );
      case AppThemeMode.oneDark:
        // One Dark：Atom 编辑器深色，程序员审美
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF282C34),
          cardBackground: Color(0xFF21252B),
          appBarBackground: Color(0xFF21252B),
          appBarForeground: Color(0xFFABB2BF),
          primaryText: Color(0xFFABB2BF),
          secondaryText: Color(0xFF828997),
          divider: Color(0xFF3E4451),
          iconBackground: Color(0xFF3E4451),
          iconColor: Color(0xFF828997),
          comicReaderTopBar: Color.fromARGB(153, 40, 44, 52),
          comicReaderBackground: Color(0xFF21252B),
          chapterHeaderBackground: Color(0xFF3E4451),
          chapterHeaderText: Color(0xFFABB2BF),
          accent: Color(0xFF61AFEF),
          primaryButton: Color(0xFF61AFEF),
        );
      case AppThemeMode.solarized:
        // Solarized：Ethan Schoonover 科学配色，低对比护眼
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF002B36),
          cardBackground: Color(0xFF073642),
          appBarBackground: Color(0xFF073642),
          appBarForeground: Color(0xFF93A1A1),
          primaryText: Color(0xFF839496),
          secondaryText: Color(0xFF586E75),
          divider: Color(0xFF073642),
          iconBackground: Color(0xFF073642),
          iconColor: Color(0xFF93A1A1),
          comicReaderTopBar: Color.fromARGB(153, 0, 43, 54),
          comicReaderBackground: Color(0xFF002B36),
          chapterHeaderBackground: Color(0xFF073642),
          chapterHeaderText: Color(0xFF93A1A1),
          accent: Color(0xFF268BD2),
          primaryButton: Color(0xFF268BD2),
        );
      case AppThemeMode.gruvbox:
        // Gruvbox：复古暖色木刻风格，Vim 经典
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF282828),
          cardBackground: Color(0xFF3C3836),
          appBarBackground: Color(0xFF3C3836),
          appBarForeground: Color(0xFFEBDDB2),
          primaryText: Color(0xFFEBDDB2),
          secondaryText: Color(0xFFA89984),
          divider: Color(0xFF504945),
          iconBackground: Color(0xFF504945),
          iconColor: Color(0xFFD5C4A1),
          comicReaderTopBar: Color.fromARGB(153, 40, 40, 40),
          comicReaderBackground: Color(0xFF1D2021),
          chapterHeaderBackground: Color(0xFF504945),
          chapterHeaderText: Color(0xFFEBDDB2),
          accent: Color(0xFF83A598),
          primaryButton: Color(0xFF83A598),
        );
      case AppThemeMode.dracula:
        // Dracula：德古拉经典紫，戏剧性十足
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF282A36),
          cardBackground: Color(0xFF21222C),
          appBarBackground: Color(0xFF21222C),
          appBarForeground: Color(0xFFF8F8F2),
          primaryText: Color(0xFFF8F8F2),
          secondaryText: Color(0xFF6272A4),
          divider: Color(0xFF44475A),
          iconBackground: Color(0xFF44475A),
          iconColor: Color(0xFFF8F8F2),
          comicReaderTopBar: Color.fromARGB(153, 40, 42, 54),
          comicReaderBackground: Color(0xFF191A21),
          chapterHeaderBackground: Color(0xFF343746),
          chapterHeaderText: Color(0xFFF8F8F2),
          accent: Color(0xFFBD93F9),
          primaryButton: Color(0xFFBD93F9),
        );
      case AppThemeMode.m3Blue:
        // Material 3 蓝色种子：清爽天空蓝
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF111418),
          cardBackground: Color(0xFF191C20),
          appBarBackground: Color(0xFF1D2024),
          appBarForeground: Color(0xFFE1E2E8),
          primaryText: Color(0xFFE1E2E8),
          secondaryText: Color(0xFFC3C7CF),
          divider: Color(0xFF43474E),
          iconBackground: Color(0xFF32353A),
          iconColor: Color(0xFFC3C7CF),
          comicReaderTopBar: Color.fromARGB(153, 17, 20, 24),
          comicReaderBackground: Color(0xFF0B0E13),
          chapterHeaderBackground: Color(0xFF272A2F),
          chapterHeaderText: Color(0xFFE1E2E8),
          accent: Color(0xFFA0CAFD),
          primaryButton: Color(0xFFA0CAFD),
        );
      case AppThemeMode.m3Indigo:
        // Material 3 靛蓝种子：沉稳靛蓝
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF121318),
          cardBackground: Color(0xFF1B1B21),
          appBarBackground: Color(0xFF1F1F25),
          appBarForeground: Color(0xFFE4E1E9),
          primaryText: Color(0xFFE4E1E9),
          secondaryText: Color(0xFFC7C5D0),
          divider: Color(0xFF46464F),
          iconBackground: Color(0xFF34343A),
          iconColor: Color(0xFFC7C5D0),
          comicReaderTopBar: Color.fromARGB(153, 18, 19, 24),
          comicReaderBackground: Color(0xFF0D0E13),
          chapterHeaderBackground: Color(0xFF29292F),
          chapterHeaderText: Color(0xFFE4E1E9),
          accent: Color(0xFFBAC3FF),
          primaryButton: Color(0xFFBAC3FF),
        );
      case AppThemeMode.m3Teal:
        // Material 3 青色种子：清新青碧
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF0E1513),
          cardBackground: Color(0xFF161D1B),
          appBarBackground: Color(0xFF1A211F),
          appBarForeground: Color(0xFFDDE4E1),
          primaryText: Color(0xFFDDE4E1),
          secondaryText: Color(0xFFBEC9C5),
          divider: Color(0xFF3F4946),
          iconBackground: Color(0xFF303634),
          iconColor: Color(0xFFBEC9C5),
          comicReaderTopBar: Color.fromARGB(153, 14, 21, 19),
          comicReaderBackground: Color(0xFF090F0E),
          chapterHeaderBackground: Color(0xFF252B2A),
          chapterHeaderText: Color(0xFFDDE4E1),
          accent: Color(0xFF82D5C7),
          primaryButton: Color(0xFF82D5C7),
        );
      case AppThemeMode.m3Orange:
        // Material 3 橙色种子：温暖夕阳
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF1A110F),
          cardBackground: Color(0xFF231917),
          appBarBackground: Color(0xFF271D1B),
          appBarForeground: Color(0xFFF1DFDA),
          primaryText: Color(0xFFF1DFDA),
          secondaryText: Color(0xFFD8C2BC),
          divider: Color(0xFF53433F),
          iconBackground: Color(0xFF3D322F),
          iconColor: Color(0xFFD8C2BC),
          comicReaderTopBar: Color.fromARGB(153, 26, 17, 15),
          comicReaderBackground: Color(0xFF140C0A),
          chapterHeaderBackground: Color(0xFF322825),
          chapterHeaderText: Color(0xFFF1DFDA),
          accent: Color(0xFFFFB5A0),
          primaryButton: Color(0xFFFFB5A0),
        );
      case AppThemeMode.m3Pink:
        // Material 3 粉色种子：柔美樱粉
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF191113),
          cardBackground: Color(0xFF22191B),
          appBarBackground: Color(0xFF261D1F),
          appBarForeground: Color(0xFFF0DEE0),
          primaryText: Color(0xFFF0DEE0),
          secondaryText: Color(0xFFD6C2C4),
          divider: Color(0xFF524345),
          iconBackground: Color(0xFF3C3234),
          iconColor: Color(0xFFD6C2C4),
          comicReaderTopBar: Color.fromARGB(153, 25, 17, 19),
          comicReaderBackground: Color(0xFF140C0D),
          chapterHeaderBackground: Color(0xFF312829),
          chapterHeaderText: Color(0xFFF0DEE0),
          accent: Color(0xFFFFB2BF),
          primaryButton: Color(0xFFFFB2BF),
        );
      case AppThemeMode.m3Green:
        // Material 3 绿色种子：静谧森林
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF10140F),
          cardBackground: Color(0xFF191D17),
          appBarBackground: Color(0xFF1D211B),
          appBarForeground: Color(0xFFE0E4DB),
          primaryText: Color(0xFFE0E4DB),
          secondaryText: Color(0xFFC2C9BD),
          divider: Color(0xFF424940),
          iconBackground: Color(0xFF323630),
          iconColor: Color(0xFFC2C9BD),
          comicReaderTopBar: Color.fromARGB(153, 16, 20, 15),
          comicReaderBackground: Color(0xFF0B0F0A),
          chapterHeaderBackground: Color(0xFF272B25),
          chapterHeaderText: Color(0xFFE0E4DB),
          accent: Color(0xFFA1D39A),
          primaryButton: Color(0xFFA1D39A),
        );
      case AppThemeMode.m3BlueGrey:
        // Material 3 蓝灰种子：雾面蓝灰，中性高级
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF0F1417),
          cardBackground: Color(0xFF171C1F),
          appBarBackground: Color(0xFF1B2023),
          appBarForeground: Color(0xFFDEE3E6),
          primaryText: Color(0xFFDEE3E6),
          secondaryText: Color(0xFFC0C8CC),
          divider: Color(0xFF40484C),
          iconBackground: Color(0xFF303638),
          iconColor: Color(0xFFC0C8CC),
          comicReaderTopBar: Color.fromARGB(153, 15, 20, 23),
          comicReaderBackground: Color(0xFF0A0F11),
          chapterHeaderBackground: Color(0xFF262B2D),
          chapterHeaderText: Color(0xFFDEE3E6),
          accent: Color(0xFF8AD0EE),
          primaryButton: Color(0xFF8AD0EE),
        );
      case AppThemeMode.vanilla:
        // 极简中性灰：无彩色系，最纯净的阅读环境
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF121212),
          cardBackground: Color(0xFF1E1E1E),
          appBarBackground: Color(0xFF1E1E1E),
          appBarForeground: Color(0xFFE0E0E0),
          primaryText: Color(0xFFE0E0E0),
          secondaryText: Color(0xFF9E9E9E),
          divider: Color(0xFF2C2C2C),
          iconBackground: Color(0xFF2A2A2A),
          iconColor: Color(0xFFBDBDBD),
          comicReaderTopBar: Color.fromARGB(153, 18, 18, 18),
          comicReaderBackground: Color(0xFF0D0D0D),
          chapterHeaderBackground: Color(0xFF262626),
          chapterHeaderText: Color(0xFFE0E0E0),
          accent: Color(0xFF90A4AE),
          primaryButton: Color(0xFF90A4AE),
        );
      case AppThemeMode.github:
        // GitHub Primer：代码托管平台经典配色
        return const AppColorScheme(
          scaffoldBackground: Color(0xFF0D1117),
          cardBackground: Color(0xFF151B23),
          appBarBackground: Color(0xFF151B23),
          appBarForeground: Color(0xFFF0F6FC),
          primaryText: Color(0xFFF0F6FC),
          secondaryText: Color(0xFF9198A1),
          divider: Color(0xFF3D444D),
          iconBackground: Color(0xFF212830),
          iconColor: Color(0xFF9198A1),
          comicReaderTopBar: Color.fromARGB(153, 13, 17, 23),
          comicReaderBackground: Color(0xFF010409),
          chapterHeaderBackground: Color(0xFF212830),
          chapterHeaderText: Color(0xFFF0F6FC),
          accent: Color(0xFF4493F8),
          primaryButton: Color(0xFF1F6FEB),
        );
    }
  }

  /// 主题模式的中文名（用于 UI 显示）
  static String displayName(AppThemeMode mode) {
    switch (mode) {
      case AppThemeMode.light:
        return '默认白';
      case AppThemeMode.dark:
        return '夜间黑';
      case AppThemeMode.eyeCare:
        return '豆沙绿';
      case AppThemeMode.lightYellow:
        return '淡黄色';
      case AppThemeMode.sepia:
        return '羊皮纸';
      case AppThemeMode.blueDark:
        return '深蓝夜间';
      case AppThemeMode.catppuccin:
        return '猫猫粉彩';
      case AppThemeMode.nord:
        return '极地蓝';
      case AppThemeMode.oneDark:
        return '原子深色';
      case AppThemeMode.solarized:
        return '日晒';
      case AppThemeMode.gruvbox:
        return '复古木刻';
      case AppThemeMode.dracula:
        return '德古拉紫';
      case AppThemeMode.m3Blue:
        return '天空蓝';
      case AppThemeMode.m3Indigo:
        return '靛蓝';
      case AppThemeMode.m3Teal:
        return '青碧';
      case AppThemeMode.m3Orange:
        return '暖橙';
      case AppThemeMode.m3Pink:
        return '樱粉';
      case AppThemeMode.m3Green:
        return '森绿';
      case AppThemeMode.m3BlueGrey:
        return '雾灰蓝';
      case AppThemeMode.vanilla:
        return '极简灰';
      case AppThemeMode.github:
        return 'GitHub';
    }
  }
}
