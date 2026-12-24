import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';

/// 加密 PDF 密码持久化缓存
///
/// 按文件路径保存用户输入的 PDF 密码，存于应用文档目录 `pdf_passwords.json`，
/// 重进阅读器 / 重启应用后免重复输入。数据存于应用私有目录。
class PdfPasswordCache {
  PdfPasswordCache._();

  static Map<String, String> _cache = {};
  static bool _loaded = false;

  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}${Platform.pathSeparator}pdf_passwords.json');
  }

  /// 加载缓存（幂等，首次调用后不再读盘）
  static Future<void> load() async {
    if (_loaded) return;
    try {
      final f = await _file();
      if (await f.exists()) {
        final json = jsonDecode(await f.readAsString());
        if (json is Map<String, dynamic>) {
          _cache = json.map((k, v) => MapEntry(k, v.toString()));
        }
      }
    } catch (_) {
      _cache = {};
    }
    _loaded = true;
  }

  /// 取某 PDF 的密码（未加载时先加载）
  static Future<String?> get(String path) async {
    await load();
    return _cache[path];
  }

  /// 保存密码（同时写盘）
  static Future<void> put(String path, String password) async {
    if (!_loaded) await load();
    _cache[path] = password;
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode(_cache));
    } catch (_) {}
  }
}