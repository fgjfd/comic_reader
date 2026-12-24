import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'comic_source.dart';

/// 漫蛙源异常：message 为可直接展示给用户的中文说明
class ManwaSourceException implements Exception {
  final String message;

  const ManwaSourceException(this.message);

  @override
  String toString() => message;
}

/// 漫蛙1（manwacx.cc）在线漫画源。
///
/// 仅访问公开搜索/详情/章节/图片接口；VIP/付费章节只在列表中标记为锁定，
/// 下载器会跳过这些章节，不做任何绕过。
class ManwaSource implements ComicSource {
  static const String _kBaseUrl = 'https://www.manwacx.cc/';
  static const String _kUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/151.0.0.0 Safari/537.36';
  static const String _kAesKey = '0B6666A0-BB59-1381-B746-a0E4C9AC';
  static const int _kIvLength = 16;

  static const Duration _apiTimeout = Duration(seconds: 18);
  static const Duration _imageTimeout = Duration(seconds: 25);

  static final ManwaSource instance = ManwaSource._('manwa1', '漫蛙1');

  /// 原下载器中的漫蛙1–4 为同一站点/接口的 4 个副本，全部保留入口。
  static final List<ManwaSource> allInstances = <ManwaSource>[
    instance,
    ManwaSource._('manwa2', '漫蛙2'),
    ManwaSource._('manwa3', '漫蛙3'),
    ManwaSource._('manwa4', '漫蛙4'),
  ];

  @override
  final String id;

  @override
  final String name;

  ManwaSource._(this.id, this.name);

  Map<String, String> get _apiHeaders => {
    'User-Agent': _kUserAgent,
    'Accept': 'application/json',
    'Referer': _kBaseUrl,
  };

  @override
  String get baseUrl => _kBaseUrl;

  @override
  String get imageReferer => _kBaseUrl;

  @override
  Map<String, String> get imageHeaders => {
    'User-Agent': _kUserAgent,
    'Referer': imageReferer,
  };

  @override
  Future<List<SourceComicSummary>> search(String keyword) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final uri = Uri.parse(
      '${_kBaseUrl}api/search?keyword=${Uri.encodeQueryComponent(kw)}',
    );
    final map = await _requestJson(uri);
    final data = map['data'];
    List<dynamic> rawList = const [];
    if (data is Map) {
      final list = data['list'];
      if (list is List) rawList = list;
    } else if (data is List) {
      rawList = data;
    }

    final result = <SourceComicSummary>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final id = _str(item['id']);
      if (id.isEmpty) continue;
      result.add(
        SourceComicSummary(
          id: id,
          title: _str(item['title'] ?? item['name']),
          author: _str(item['author']),
          coverUrl: _resolveUrl(_str(item['cover'] ?? item['cover_url'])),
          description: _str(item['intro'] ?? item['description']),
          tags: _parseTags(item['tags']),
        ),
      );
    }
    return result;
  }

  @override
  Future<SourceComicDetail> getDetail(String comicId) async {
    final id = comicId.trim();
    if (id.isEmpty) {
      throw const ManwaSourceException('漫画 ID 不能为空');
    }

    final infoUri = Uri.parse(
      '${_kBaseUrl}api/comic/${Uri.encodeComponent(id)}',
    );
    final infoMap = await _requestJson(infoUri);
    final infoData = infoMap['data'];
    final info = infoData is Map
        ? Map<String, dynamic>.from(infoData)
        : <String, dynamic>{};

    final chaptersUri = Uri.parse(
      '${_kBaseUrl}api/comic/${Uri.encodeComponent(id)}/chapters',
    );
    final chaptersMap = await _requestJson(chaptersUri);
    final chaptersData = chaptersMap['data'];
    List<dynamic> rawChapters = const [];
    if (chaptersData is Map) {
      final list = chaptersData['list'];
      if (list is List) rawChapters = list;
    } else if (chaptersData is List) {
      rawChapters = chaptersData;
    }

    // 记录原始位置，按 sortId 升序排序（相同 sortId 保持接口顺序）
    final parsed = <({int sortId, int pos, Map<String, dynamic> item})>[];
    for (var i = 0; i < rawChapters.length; i++) {
      final raw = rawChapters[i];
      if (raw is! Map) continue;
      final item = Map<String, dynamic>.from(raw);
      final sortId = _int(
        item['sortId'] ?? item['sort_id'] ?? item['sort'] ?? item['order'],
      );
      parsed.add((sortId: sortId, pos: i, item: item));
    }
    parsed.sort((a, b) {
      final bySort = a.sortId.compareTo(b.sortId);
      if (bySort != 0) return bySort;
      return a.pos.compareTo(b.pos);
    });

    final chapters = <SourceChapter>[];
    for (var i = 0; i < parsed.length; i++) {
      final item = parsed[i].item;
      final chId = _str(item['id'] ?? item['chapterId'] ?? item['chapter_id']);
      if (chId.isEmpty) continue;
      final isVip = _bool(item['isVip'] ?? item['is_vip']);
      final coin = _int(item['coin']);
      final index = chapters.length + 1;
      final title = _str(item['title'] ?? item['name']);
      final picCount = _int(
        item['picCount'] ??
            item['pic_count'] ??
            item['imageCount'] ??
            item['image_count'],
      );
      chapters.add(
        SourceChapter(
          id: chId,
          title: title.isEmpty ? '第 $index 话' : title,
          index: index,
          locked: isVip || coin > 0,
          imageCount: picCount,
        ),
      );
    }

    return SourceComicDetail(
      id: _str(info['id'] ?? info['comicId']).isEmpty
          ? id
          : _str(info['id'] ?? info['comicId']),
      title: _str(info['title'] ?? info['name']),
      author: _str(info['author']),
      coverUrl: _resolveUrl(_str(info['cover'] ?? info['cover_url'])),
      description: _str(info['intro'] ?? info['description']),
      tags: _parseTags(info['tags']),
      chapters: chapters,
    );
  }

  @override
  Future<List<SourceImage>> getChapterImages(String chapterId) async {
    final id = chapterId.trim();
    if (id.isEmpty) {
      throw const ManwaSourceException('章节 ID 不能为空');
    }

    final images = <SourceImage>[];
    const pageSize = 100;
    var page = 1;
    while (true) {
      final uri = Uri.parse(
        '${_kBaseUrl}api/comic/image/${Uri.encodeComponent(id)}'
        '?page=$page&page_size=$pageSize',
      );
      final map = await _requestJson(uri);
      final data = map['data'];
      if (data is! Map) break;

      final imagesRaw = data['images'];
      if (imagesRaw is List) {
        for (final item in imagesRaw) {
          if (item is Map) {
            final url = _resolveUrl(_str(item['url']));
            if (url.isEmpty) continue;
            images.add(
              SourceImage(
                url: url,
                width: _int(item['width']),
                height: _int(item['height']),
              ),
            );
          } else if (item is String && item.trim().isNotEmpty) {
            images.add(SourceImage(url: _resolveUrl(item.trim())));
          }
        }
      }

      final pagination = data['pagination'];
      var totalPages = 1;
      if (pagination is Map) {
        totalPages = _int(
          pagination['total_pages'] ??
              pagination['totalPages'] ??
              pagination['last_page'],
        );
      }
      if (totalPages < 1) totalPages = 1;
      if (page >= totalPages) break;
      page++;
      // 防御异常分页数据导致无限循环
      if (page > 200) break;
    }
    return images;
  }

  @override
  Future<Uint8List> fetchImageBytes(String url) async {
    final resolved = _resolveUrl(url);
    if (resolved.isEmpty) {
      throw const ManwaSourceException('图片地址为空');
    }
    final uri = Uri.parse(resolved);
    final resp = await _get(uri, headers: imageHeaders, timeout: _imageTimeout);
    if (resp.statusCode != 200) {
      throw ManwaSourceException('图片下载失败（HTTP ${resp.statusCode}）');
    }
    if (resp.bodyBytes.isEmpty) {
      throw const ManwaSourceException('图片下载失败：服务器返回空内容');
    }
    return decryptImageBytes(resp.bodyBytes);
  }

  // ---------------------------------------------------------------------------
  // 图片解密（AES-256-CBC + PKCS7；前 16 字节为 IV）
  // ---------------------------------------------------------------------------

  /// 解密图片字节：
  /// - 已带图片魔数（JPEG/PNG/WebP/GIF）则原样返回；
  /// - 否则按 `IV(16 字节) + AES-256-CBC/PKCS7 密文` 解密；
  /// - 解密结果必须是有效图片魔数，否则抛出 [ManwaSourceException]。
  static Uint8List decryptImageBytes(Uint8List raw) {
    if (raw.isEmpty) {
      throw const ManwaSourceException('图片数据为空');
    }
    if (_hasImageMagic(raw)) {
      return raw;
    }

    final keyBytes = utf8.encode(_kAesKey);
    if (keyBytes.length != 32) {
      throw const ManwaSourceException('图片解密配置错误：密钥长度必须为 32 字节');
    }
    if (raw.length < _kIvLength + 16 || (raw.length - _kIvLength) % 16 != 0) {
      throw const ManwaSourceException('图片解密失败：密文格式无效');
    }

    try {
      final iv = enc.IV(raw.sublist(0, _kIvLength));
      final cipherText = enc.Encrypted(raw.sublist(_kIvLength));
      final encrypter = enc.Encrypter(
        enc.AES(
          enc.Key.fromUtf8(_kAesKey),
          mode: enc.AESMode.cbc,
          padding: 'PKCS7',
        ),
      );
      final decrypted = Uint8List.fromList(
        encrypter.decryptBytes(cipherText, iv: iv),
      );
      if (!_hasImageMagic(decrypted)) {
        throw const ManwaSourceException('图片解密失败：解密结果不是有效图片');
      }
      return decrypted;
    } on ManwaSourceException {
      rethrow;
    } catch (e) {
      debugPrint('漫蛙图片解密失败: $e');
      throw const ManwaSourceException('图片解密失败：数据损坏或密钥不匹配');
    }
  }

  static bool _hasImageMagic(Uint8List b) {
    // JPEG: FF D8 FF
    if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
      return true;
    }
    // PNG: 89 50 4E 47
    if (b.length >= 4 &&
        b[0] == 0x89 &&
        b[1] == 0x50 &&
        b[2] == 0x4E &&
        b[3] == 0x47) {
      return true;
    }
    // WebP: RIFF....WEBP
    if (b.length >= 12 &&
        b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50) {
      return true;
    }
    // GIF: GIF8
    if (b.length >= 4 &&
        b[0] == 0x47 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x38) {
      return true;
    }
    return false;
  }

  // ---------------------------------------------------------------------------
  // 网络与解析辅助
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> _requestJson(Uri uri) async {
    final resp = await _get(uri, headers: _apiHeaders, timeout: _apiTimeout);
    if (resp.statusCode != 200) {
      throw ManwaSourceException('请求失败（HTTP ${resp.statusCode}）');
    }
    if (resp.bodyBytes.isEmpty) {
      throw const ManwaSourceException('服务器返回空响应');
    }

    final dynamic decoded;
    try {
      decoded = json.decode(utf8.decode(resp.bodyBytes));
    } catch (_) {
      throw const ManwaSourceException('返回数据解析失败');
    }
    if (decoded is! Map) {
      throw const ManwaSourceException('返回数据格式错误');
    }
    final map = Map<String, dynamic>.from(decoded);
    final code = _int(map['code']);
    if (code != 200) {
      final msg = _str(
        map['msg'] ?? map['message'] ?? map['error'] ?? map['errorMsg'],
      );
      throw ManwaSourceException(msg.isEmpty ? '接口返回错误（code=$code）' : msg);
    }
    return map;
  }

  Future<http.Response> _get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  }) async {
    try {
      return await http.get(uri, headers: headers).timeout(timeout);
    } on TimeoutException {
      throw const ManwaSourceException('网络请求超时，请检查网络后重试');
    } on SocketException catch (e) {
      throw ManwaSourceException('网络连接失败：${e.message}');
    } on http.ClientException catch (e) {
      throw ManwaSourceException('网络请求失败：${e.message}');
    }
  }

  String _resolveUrl(String raw) {
    final u = raw.trim();
    if (u.isEmpty) return '';
    if (u.startsWith('//')) return 'https:$u';
    if (u.startsWith('http://') || u.startsWith('https://')) return u;
    if (u.startsWith('/')) {
      return '${_kBaseUrl.replaceFirst(RegExp(r'/+$'), '')}$u';
    }
    return '$_kBaseUrl$u';
  }

  static String _str(dynamic value) {
    if (value == null) return '';
    return value.toString().trim();
  }

  static int _int(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) {
      return int.tryParse(value.trim()) ??
          double.tryParse(value.trim())?.toInt() ??
          0;
    }
    return 0;
  }

  static bool _bool(dynamic value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final v = value.trim().toLowerCase();
      return v == 'true' || v == '1';
    }
    return false;
  }

  static List<String> _parseTags(dynamic raw) {
    if (raw is List) {
      return raw
          .map((e) => _str(e))
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
    }
    if (raw is String) {
      return raw
          .split(RegExp(r'[,，、]'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
    }
    return const [];
  }
}
