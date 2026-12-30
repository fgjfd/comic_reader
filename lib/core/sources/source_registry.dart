import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'comic_source.dart';
import 'script_source.dart';

/// 可插拔站点脚本管理器。
///
/// - 内置脚本位于 `assets/sources/*.json`（软件与站点规则分离）
/// - 用户可从手机导入 JSON 脚本，保存到应用文档目录 `sources/<id>.json`
/// - 导入后自动识别站点 id/name 并加入源列表（同 id 覆盖内置脚本）
class SourceRegistry {
  SourceRegistry._();

  static const List<String> builtinScriptNames = [
    'manwa1',
    'manwa2',
    'manwa3',
    'caigle',
    'wmh',
    'baozimh',
    'gmh',
    'haoduoman',
    'haoguoman8_crawler',
    'dumanwu',
  ];

  static final ValueNotifier<List<ComicSource>> notifier =
      ValueNotifier<List<ComicSource>>(const []);

  static List<ComicSource> get all => notifier.value;

  static bool _loaded = false;

  /// 首次调用加载内置脚本 + 用户脚本；`force` 强制重新加载。
  static Future<void> ensureLoaded({bool force = false}) async {
    if (_loaded && !force) return;
    _loaded = true;
    await reload();
  }

  static Future<void> reload() async {
    final map = <String, ScriptComicSource>{};

    for (final name in builtinScriptNames) {
      try {
        final text = await rootBundle.loadString('assets/sources/$name.json');
        final script = SourceScript.fromJsonString(text);
        map[script.id] = ScriptComicSource(script);
      } catch (e) {
        debugPrint('加载内置站点脚本 $name 失败: $e');
      }
    }

    try {
      final dir = await _sourcesDir();
      if (await dir.exists()) {
        await for (final entity in dir.list()) {
          if (entity is! File || !entity.path.toLowerCase().endsWith('.json')) {
            continue;
          }
          try {
            final text = await entity.readAsString();
            final script = SourceScript.fromJsonString(text);
            map[script.id] = ScriptComicSource(script);
          } catch (e) {
            debugPrint('加载用户站点脚本 ${entity.path} 失败: $e');
          }
        }
      }
    } catch (e) {
      debugPrint('加载用户站点脚本目录失败: $e');
    }

    notifier.value = List<ComicSource>.unmodifiable(map.values);
  }

  /// 从 JSON 文本导入站点脚本，写入应用文档目录并刷新源列表。
  static Future<SourceScript> importScriptText(String text) async {
    final script = SourceScript.fromJsonString(text);
    final dir = await _sourcesDir();
    final file = File(p.join(dir.path, '${script.id}.json'));
    await file.writeAsString(text, flush: true);
    await reload();
    return script;
  }

  static Future<SourceScript> importScriptFile(String path) async {
    final text = await File(path).readAsString();
    return importScriptText(text);
  }

  static Future<Directory> _sourcesDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'sources'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }
}
