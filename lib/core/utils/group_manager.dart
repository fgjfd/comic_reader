import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'dart:io';
import 'package:path_provider/path_provider.dart';

/// 自定义分组（文件夹 / 书架层）
///
/// 两类数据相互独立：
/// - kind = 'folder'：文件夹分类（分类排序首页的文件夹网格）
/// - kind = 'shelf'：书架层（书架分类首页的一层层书架）
class CustomGroup {
  final String id;
  String name;

  /// 类型：'folder' = 文件夹分类，'shelf' = 书架层（旧数据默认 folder）
  String kind;

  /// 组内漫画名列表（一本书可属于多个组）
  final List<String> comicNames;

  CustomGroup({
    required this.id,
    required this.name,
    required this.comicNames,
    this.kind = 'folder',
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'comicNames': comicNames,
    'kind': kind,
  };

  factory CustomGroup.fromJson(Map<String, dynamic> json) {
    return CustomGroup(
      id: json['id'] as String,
      name: json['name'] as String,
      comicNames: (json['comicNames'] as List?)?.cast<String>() ?? [],
      kind: json['kind'] as String? ?? 'folder',
    );
  }
}

/// 自定义分组管理器（单例）
///
/// 数据持久化在应用文档目录的 groups.json。
class GroupManager {
  static final GroupManager _instance = GroupManager._internal();
  factory GroupManager() => _instance;
  GroupManager._internal();

  List<CustomGroup> groups = [];
  bool _loaded = false;

  Future<File> _getFile() async {
    final appDir = await getApplicationDocumentsDirectory();
    return File('${appDir.path}${Platform.pathSeparator}groups.json');
  }

  /// 加载分组（内存缓存，首次后不再读盘）
  Future<void> loadGroups() async {
    if (_loaded) return;
    try {
      final file = await _getFile();
      if (file.existsSync()) {
        final json = jsonDecode(file.readAsStringSync()) as List;
        groups = json
            .map((e) => CustomGroup.fromJson(e as Map<String, dynamic>))
            .toList();
      }
    } catch (e) {
      debugPrint('加载分组失败: $e');
      groups = [];
    }
    _loaded = true;
  }

  Future<void> _save() async {
    try {
      final file = await _getFile();
      await file.writeAsString(
        jsonEncode(groups.map((g) => g.toJson()).toList()),
      );
    } catch (e) {
      debugPrint('保存分组失败: $e');
    }
  }

  /// 新建分组（[kind] = 'folder' 文件夹分类 / 'shelf' 书架层）
  Future<CustomGroup> createGroup(String name, {String kind = 'folder'}) async {
    await loadGroups();
    final group = CustomGroup(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      name: name,
      comicNames: [],
      kind: kind,
    );
    groups.add(group);
    await _save();
    return group;
  }

  /// 文件夹分类（分类排序首页显示）
  List<CustomGroup> folders() {
    return groups.where((g) => g.kind == 'folder').toList();
  }

  /// 书架层（书架分类首页显示）
  List<CustomGroup> shelves() {
    return groups.where((g) => g.kind == 'shelf').toList();
  }

  /// 删除分组（仅删分组，不动里面的书）
  Future<void> deleteGroup(String id) async {
    await loadGroups();
    groups.removeWhere((g) => g.id == id);
    await _save();
  }

  /// 重命名分组
  Future<void> renameGroup(String id, String newName) async {
    await loadGroups();
    for (final g in groups) {
      if (g.id == id) g.name = newName;
    }
    await _save();
  }

  /// 把若干本书加入分组（去重）
  Future<void> addComicsToGroup(String id, List<String> names) async {
    await loadGroups();
    for (final g in groups) {
      if (g.id == id) {
        for (final n in names) {
          if (!g.comicNames.contains(n)) g.comicNames.add(n);
        }
      }
    }
    await _save();
  }

  /// 把一本书移出分组
  Future<void> removeComicFromGroup(String id, String name) async {
    await loadGroups();
    for (final g in groups) {
      if (g.id == id) g.comicNames.remove(name);
    }
    await _save();
  }

  /// 按 id 列表重排分组顺序（书架层拖拽换位）
  Future<void> reorderGroups(List<String> orderedIds) async {
    await loadGroups();
    final byId = {for (final g in groups) g.id: g};
    groups
      ..clear()
      ..addAll(orderedIds.map((id) => byId[id]).whereType<CustomGroup>());
    await _save();
  }

  /// 重排组内书顺序（书架层/文件夹内书拖拽换序）
  Future<void> reorderComicNames(String id, List<String> orderedNames) async {
    await loadGroups();
    for (final g in groups) {
      if (g.id == id) {
        g.comicNames
          ..clear()
          ..addAll(orderedNames);
      }
    }
    await _save();
  }

  /// 批量删书后从所有分组中移除（防止残留失效引用）
  Future<void> removeComicsFromAllGroups(List<String> names) async {
    await loadGroups();
    var changed = false;
    for (final g in groups) {
      for (final n in names) {
        changed = g.comicNames.remove(n) || changed;
      }
    }
    if (changed) await _save();
  }

  /// 漫画改名后同步分组中的名称
  Future<void> renameComicInGroups(String oldName, String newName) async {
    await loadGroups();
    var changed = false;
    for (final g in groups) {
      final i = g.comicNames.indexOf(oldName);
      if (i >= 0) {
        g.comicNames[i] = newName;
        changed = true;
      }
    }
    if (changed) await _save();
  }

  /// 统一清理数据后重置内存分组状态。
  void resetAfterDataClear() {
    groups = [];
    _loaded = true;
  }
}
