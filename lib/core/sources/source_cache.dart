import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'comic_source.dart';

/// 在线阅读的临时图片磁盘缓存。
///
/// 文件存放在系统临时目录 `source_cache/<sourceId>/<comicId>/<chapterId>/0001.webp`，
/// 同一页并发请求自动去重；下载到书架由 SourceDownloadService 负责，
/// 二者互不依赖，网上阅读不会写入书架。
class SourceCache {
  SourceCache._();

  static final Map<String, Future<File>> _inflight = {};

  /// 查找已缓存的页面文件（任意支持的扩展名）。
  static Future<File?> find(
    String sourceId,
    String comicId,
    String chapterId,
    int index,
  ) async {
    final dir = await _dirFor(sourceId, comicId, chapterId);
    final prefix = index.toString().padLeft(4, '0');
    for (final ext in const ['webp', 'jpg', 'png', 'gif']) {
      final f = File(p.join(dir.path, '$prefix.$ext'));
      if (await f.exists()) return f;
    }
    return null;
  }

  /// 获取页面文件：命中缓存直接返回，否则通过源拉取/解密后原子写入。
  static Future<File> fetchPage(
    ComicSource source,
    String comicId,
    String chapterId,
    int index,
    SourceImage image,
  ) {
    final key = '${source.id}|$comicId|$chapterId|$index';
    final running = _inflight[key];
    if (running != null) return running;

    final future = _doFetch(source, comicId, chapterId, index, image);
    _inflight[key] = future;
    return future.whenComplete(() {
      _inflight.remove(key);
    });
  }

  static Future<File> _doFetch(
    ComicSource source,
    String comicId,
    String chapterId,
    int index,
    SourceImage image,
  ) async {
    final existing = await find(source.id, comicId, chapterId, index);
    if (existing != null) return existing;

    final bytes = await source.fetchImageBytes(image.url);
    if (bytes.isEmpty) {
      throw Exception('图片内容为空');
    }
    final ext = extensionForBytes(bytes);
    final dir = await _dirFor(source.id, comicId, chapterId);
    final file = File(
      p.join(dir.path, '${index.toString().padLeft(4, '0')}.$ext'),
    );
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    try {
      if (await file.exists()) await file.delete();
      await tmp.rename(file.path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
    return file;
  }

  /// 根据图片字节魔数选择扩展名。
  static String extensionForBytes(Uint8List b) {
    if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
      return 'jpg';
    }
    if (b.length >= 8 &&
        b[0] == 0x89 &&
        b[1] == 0x50 &&
        b[2] == 0x4E &&
        b[3] == 0x47) {
      return 'png';
    }
    if (b.length >= 12 &&
        b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50) {
      return 'webp';
    }
    if (b.length >= 6 &&
        b[0] == 0x47 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x38) {
      return 'gif';
    }
    return 'jpg';
  }

  /// 清理全部在线缓存（可后续在设置里调用）。
  static Future<void> clearAll() async {
    final base = await getTemporaryDirectory();
    final dir = Directory(p.join(base.path, 'source_cache'));
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  static Future<Directory> _dirFor(
    String sourceId,
    String comicId,
    String chapterId,
  ) async {
    final base = await getTemporaryDirectory();
    final dir = Directory(
      p.join(
        base.path,
        'source_cache',
        _safe(sourceId),
        _safe(comicId),
        _safe(chapterId),
      ),
    );
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static String _safe(String value) {
    final cleaned = value.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final short = cleaned.length <= 48 ? cleaned : cleaned.substring(0, 48);
    return '${short}_${value.hashCode.toRadixString(16)}';
  }
}
