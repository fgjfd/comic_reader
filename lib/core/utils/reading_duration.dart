import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';

/// 阅读时长统计服务
///
/// 按天累计阅读时长，数据存于应用文档目录 `reading_duration.json`：
/// ```json
/// { "2026-08-18": 42, "2026-08-17": 15 }
/// ```
/// 值为当天累计分钟数（四舍五入到分钟）。
class ReadingDurationService {
  ReadingDurationService._();

  static Map<String, int> _cache = {};
  static bool _loaded = false;

  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/reading_duration.json');
  }

  /// 加载全部阅读时长数据（分钟）
  static Future<void> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) {
        _cache = {};
        _loaded = true;
        return;
      }
      final json = jsonDecode(await f.readAsString());
      if (json is Map<String, dynamic>) {
        _cache = json.map((k, v) => MapEntry(k, (v as num?)?.toInt() ?? 0));
      }
    } catch (_) {
      _cache = {};
    }
    _loaded = true;
  }

  /// 今天的日期键（本地时区 yyyy-MM-dd）
  static String _todayKey() {
    final n = DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
  }

  /// 累加阅读时长（自动按天累计，分钟取整）
  static Future<void> add(Duration duration) async {
    if (!_loaded) await load();
    final minutes = duration.inMinutes;
    if (minutes <= 0) return;
    final key = _todayKey();
    _cache[key] = (_cache[key] ?? 0) + minutes;
    await save();
  }

  /// 今天累计阅读时长（分钟）
  static Future<int> todayMinutes() async {
    if (!_loaded) await load();
    return _cache[_todayKey()] ?? 0;
  }

  /// 今日累计时长格式化："1 小时 23 分" / "45 分"
  static String formatMinutes(int minutes) {
    if (minutes <= 0) return '0 分';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h == 0) return '$m 分';
    if (m == 0) return '$h 小时';
    return '$h 小时 $m 分';
  }

  static Future<void> save() async {
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode(_cache));
    } catch (_) {}
  }
}
