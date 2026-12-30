import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:html/dom.dart';
import 'package:http/http.dart' as http;

import 'comic_source.dart';
import 'source_utils.dart';

/// 站点脚本异常（格式校验/解析失败等，可直接展示给用户）。
class SourceScriptException implements Exception {
  final String message;
  const SourceScriptException(this.message);

  @override
  String toString() => message;
}

/// 可插拔站点脚本（JSON，schema=1）。
///
/// 软件只包含通用解析引擎，站点规则放在独立脚本文件中，
/// 内置脚本位于 `assets/sources/*.json`，也可从手机导入自定义脚本。
class SourceScript {
  final Map<String, dynamic> data;

  SourceScript._(this.data);

  factory SourceScript.fromJsonString(String source) {
    dynamic decoded;
    try {
      decoded = jsonDecode(source);
    } catch (e) {
      throw SourceScriptException('脚本不是有效的 JSON：$e');
    }
    if (decoded is! Map) {
      throw const SourceScriptException('脚本根节点必须是 JSON 对象');
    }
    final map = Map<String, dynamic>.from(decoded);
    if (map['schema'] != 1) {
      throw const SourceScriptException('不支持的脚本版本（需要 schema = 1）');
    }
    String requireString(String key) {
      final v = map[key];
      if (v is! String || v.trim().isEmpty) {
        throw SourceScriptException('脚本缺少必填字段：$key');
      }
      return v.trim();
    }

    final id = requireString('id');
    requireString('name');
    final base = requireString('baseUrl');
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$').hasMatch(id)) {
      throw const SourceScriptException('脚本 id 只能包含字母、数字、下划线和短横线');
    }
    if (!base.startsWith('http://') && !base.startsWith('https://')) {
      throw const SourceScriptException('baseUrl 必须以 http:// 或 https:// 开头');
    }
    for (final section in const ['search', 'detail', 'images']) {
      if (map[section] is! Map) {
        throw SourceScriptException('脚本缺少 $section 配置对象');
      }
    }
    return SourceScript._(map);
  }

  String get id => data['id'] as String;
  String get name => (data['name'] as String).trim();
  String get baseUrl => (data['baseUrl'] as String).trim();
  String get imageReferer {
    final v = data['imageReferer'];
    if (v is String && v.trim().isNotEmpty) return v.trim();
    return baseUrl;
  }

  Map<String, dynamic> get search =>
      Map<String, dynamic>.from(data['search'] as Map);
  Map<String, dynamic> get detail =>
      Map<String, dynamic>.from(data['detail'] as Map);
  Map<String, dynamic> get images =>
      Map<String, dynamic>.from(data['images'] as Map);

  /// 脚本声明可浏览的分类（无则空）
  List<SourceCategory> get categoryList {
    final raw = data['categories'];
    if (raw is! List) return const [];
    final out = <SourceCategory>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final id = item['id']?.toString().trim() ?? '';
      final name = item['name']?.toString().trim() ?? '';
      if (id.isEmpty || name.isEmpty) continue;
      out.add(SourceCategory(id: id, name: name));
    }
    return out;
  }

  Map<String, dynamic>? get categoryConfig => data['category'] is Map
      ? Map<String, dynamic>.from(data['category'] as Map)
      : null;

  Map<String, dynamic>? get homeConfig => data['home'] is Map
      ? Map<String, dynamic>.from(data['home'] as Map)
      : null;

  Map<String, dynamic>? get speedTestConfig => data['speedTest'] is Map
      ? Map<String, dynamic>.from(data['speedTest'] as Map)
      : null;

  int get timeoutSeconds => (data['timeoutSeconds'] as num?)?.toInt() ?? 20;
  int get retries => (data['retries'] as num?)?.toInt() ?? 2;
  Map<String, String> get headers => _stringMap(data['headers']);
  Map<String, String> get imageHeaders => _stringMap(data['imageHeaders']);
  Map<String, dynamic>? get imageDecrypt => data['imageDecrypt'] is Map
      ? Map<String, dynamic>.from(data['imageDecrypt'] as Map)
      : null;

  static Map<String, String> _stringMap(dynamic raw) {
    final result = <String, String>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        if (v != null) result[k.toString()] = v.toString();
      });
    }
    return result;
  }
}

class _FetchedDoc {
  final dynamic data;
  final String text;
  final String url;
  final bool json;
  Document? _document;

  _FetchedDoc({
    required this.data,
    required this.text,
    required this.url,
    required this.json,
  });

  Document get document => _document ??= SourceUtils.parseHtml(text);
}

class _Ctx {
  final Map<String, String> vars;
  final String baseUrl;
  final bool json;

  const _Ctx(this.vars, this.baseUrl, {required this.json});
}

/// 通用脚本漫画源：解析并执行 JSON 站点脚本。
class ScriptComicSource implements ComicSource {
  final SourceScript script;

  ScriptComicSource(this.script);

  static const String _defaultUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/151.0.0.0 Safari/537.36';

  @override
  String get id => script.id;

  @override
  String get name => script.name;

  @override
  String get baseUrl => script.baseUrl;

  @override
  String get imageReferer => script.imageReferer;

  @override
  Map<String, String> get imageHeaders {
    final h = <String, String>{};
    h.addAll(script.headers);
    h.addAll(script.imageHeaders);
    if (!h.keys.any((k) => k.toLowerCase() == 'referer') &&
        imageReferer.isNotEmpty) {
      h['Referer'] = imageReferer;
    }
    if (!h.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      h['User-Agent'] = _defaultUa;
    }
    if (!h.keys.any((k) => k.toLowerCase() == 'accept')) {
      h['Accept'] = 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8';
    }
    return h;
  }

  @override
  List<SourceCategory> get categories => script.categoryList;

  /// 复用 HTTP 连接池（keep-alive），显著降低连续请求的握手耗时。
  http.Client? _httpClient;
  http.Client get _client => _httpClient ??= http.Client();

  String _render(String template, Map<String, String> vars) {
    return template.replaceAllMapped(RegExp(r'\{\{(\w+)\}\}'), (m) {
      return vars[m.group(1)!] ?? m.group(0)!;
    });
  }

  /// 渲染请求体模板：支持嵌套 Map/List；`{{page}}` 等纯数字变量保持数字类型。
  dynamic _renderDynamic(dynamic value, Map<String, String> vars) {
    if (value is String) {
      final exact = RegExp(r'^\{\{(\w+)\}\}$').firstMatch(value);
      if (exact != null) {
        final v = vars[exact.group(1)!];
        if (v == null) return value;
        final n = int.tryParse(v);
        return n ?? v;
      }
      return _render(value, vars);
    }
    if (value is List) {
      return value.map((e) => _renderDynamic(e, vars)).toList();
    }
    if (value is Map) {
      final out = <String, dynamic>{};
      value.forEach((k, v) {
        out[k.toString()] = _renderDynamic(v, vars);
      });
      return out;
    }
    return value;
  }

  Map<String, String> _requestHeaders(Map<String, dynamic> requestSpec) {
    final headers = Map<String, String>.from(script.headers);
    final extra = requestSpec['headers'];
    if (extra is Map) {
      extra.forEach((k, v) {
        if (v != null) headers[k.toString()] = v.toString();
      });
    }
    if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      headers['User-Agent'] = _defaultUa;
    }
    return headers;
  }

  Future<http.Response> _sendWithRetry(
    String url,
    Map<String, String> headers, {
    required int timeoutSec,
    required int retries,
    String method = 'GET',
    Object? jsonBody,
    String? rawBody,
  }) async {
    Object? lastError;
    final attempts = retries < 0 ? 1 : retries + 1;
    final upperMethod = method.toUpperCase();
    for (var attempt = 0; attempt < attempts; attempt++) {
      try {
        final uri = Uri.parse(url);
        final h = Map<String, String>.from(headers);
        Future<http.Response> future;
        if (upperMethod == 'POST') {
          if (!h.keys.any((k) => k.toLowerCase() == 'content-type')) {
            h['Content-Type'] = 'application/json; charset=utf-8';
          }
          final body =
              rawBody ?? (jsonBody != null ? jsonEncode(jsonBody) : null);
          future = _client.post(uri, headers: h, body: body);
        } else {
          future = _client.get(uri, headers: h);
        }
        final resp = await future.timeout(Duration(seconds: timeoutSec));
        if (resp.statusCode >= 200 && resp.statusCode < 300) return resp;
        lastError = SourceException('请求失败（HTTP ${resp.statusCode}）');
        if (resp.statusCode < 500 && resp.statusCode != 429) break;
      } on TimeoutException {
        lastError = const SourceException('网络请求超时，请稍后重试');
      } on SocketException {
        lastError = const SourceException('网络不可用，请检查网络连接');
      } on http.ClientException {
        lastError = const SourceException('网络请求失败，请稍后重试');
      } catch (e) {
        lastError = SourceException('请求失败：$e');
      }
      if (attempt < attempts - 1) {
        await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
      }
    }
    final err = lastError;
    if (err is SourceException) throw err;
    throw SourceException(err?.toString() ?? '请求失败');
  }

  Future<_FetchedDoc> _fetchDoc(
    Map<String, dynamic> requestSpec,
    Map<String, String> vars, {
    String? overrideUrl,
  }) async {
    final urlTemplate = overrideUrl ?? (requestSpec['url'] as String? ?? '');
    final rendered = overrideUrl == null
        ? _render(urlTemplate, vars)
        : urlTemplate;
    if (rendered.trim().isEmpty) {
      throw const SourceException('脚本请求 URL 为空');
    }
    final url = SourceUtils.absoluteUrl(script.baseUrl, rendered) ?? rendered;
    final headers = _requestHeaders(requestSpec);
    final timeoutSec =
        (requestSpec['timeoutSeconds'] as num?)?.toInt() ??
        script.timeoutSeconds;
    final retries = (requestSpec['retries'] as num?)?.toInt() ?? script.retries;
    final method = overrideUrl != null
        ? 'GET'
        : ((requestSpec['method'] as String?) ?? 'GET').toUpperCase();
    final bodyRaw = overrideUrl != null ? null : requestSpec['body'];
    Object? jsonBody;
    String? rawBody;
    if (method == 'POST' && bodyRaw != null) {
      if (bodyRaw is String) {
        rawBody = _render(bodyRaw, vars);
      } else {
        jsonBody = _renderDynamic(bodyRaw, vars);
      }
    }
    final resp = await _sendWithRetry(
      url,
      headers,
      timeoutSec: timeoutSec,
      retries: retries,
      method: method,
      jsonBody: jsonBody,
      rawBody: rawBody,
    );
    final finalUrl = resp.request?.url.toString() ?? url;
    final text = utf8.decode(resp.bodyBytes, allowMalformed: true);
    final format = (requestSpec['format'] as String? ?? 'html').toLowerCase();
    if (format == 'json') {
      dynamic decoded;
      try {
        decoded = jsonDecode(text);
      } catch (e) {
        throw SourceException('返回数据解析失败：$e');
      }
      return _FetchedDoc(data: decoded, text: text, url: finalUrl, json: true);
    }
    return _FetchedDoc(data: null, text: text, url: finalUrl, json: false);
  }

  dynamic _scope(_FetchedDoc doc) => doc.json ? doc.data : doc.document;

  /// 从响应文本中按正则提取变量，供后续请求或字段模板使用。
  void _extractVarsFromText(
    dynamic spec,
    String text,
    Map<String, String> vars,
  ) {
    if (spec is! Map) return;
    for (final entry in spec.entries) {
      final value = entry.value;
      if (value is! Map) continue;
      final pattern = value['regex'];
      if (pattern is! String || pattern.isEmpty) continue;
      try {
        final match = RegExp(pattern, dotAll: true).firstMatch(text);
        if (match == null) continue;
        final group =
            (value['group'] as num?)?.toInt() ?? (match.groupCount > 0 ? 1 : 0);
        final extracted = group >= 0 && group <= match.groupCount
            ? (match.group(group) ?? '')
            : '';
        if (extracted.trim().isNotEmpty) {
          vars[entry.key.toString()] = extracted.trim();
        }
      } catch (_) {
        // 单个正则失败不影响其他变量提取
      }
    }
  }

  /// 解码 v2.apikk.top 章节接口返回的 J7r...nQ 混淆图片列表。
  ///
  /// 三段数据的长度不总是完全相等（例如总字符数除以 3 余 1 时分别是
  /// floor/ceil/floor），且数据区本身可能恰好出现 `kD` / `W4s`。
  /// 这里枚举附近的三等分候选分隔位置，并用 Base64 + JSON 解析校验结果。
  List<String> _decodeApikkImagePayload(String encoded) {
    if (!encoded.startsWith('J7r') || !encoded.endsWith('nQ')) {
      throw const SourceException('章节图片数据格式无效');
    }
    final middle = encoded.substring(3, encoded.length - 2);
    final dataLength = middle.length - 5;
    if (dataLength <= 0) throw const SourceException('章节图片数据长度不足');
    final aPositions = _findAllOccurrences(middle, 'kD');
    final bPositions = _findAllOccurrences(middle, 'W4s');
    if (aPositions.isEmpty || bPositions.isEmpty) {
      throw const SourceException('章节图片数据分隔标记无效');
    }
    final average = dataLength / 3.0;
    final candidates = <({int a, int b, double score})>[];
    for (final a in aPositions) {
      for (final b in bPositions) {
        if (b <= a + 2) continue;
        final lenA = a;
        final lenB = b - (a + 2);
        final lenC = middle.length - (b + 3);
        if (lenA <= 0 || lenB <= 0 || lenC <= 0) continue;
        var minLen = lenA;
        if (lenB < minLen) minLen = lenB;
        if (lenC < minLen) minLen = lenC;
        var maxLen = lenA;
        if (lenB > maxLen) maxLen = lenB;
        if (lenC > maxLen) maxLen = lenC;
        // 正常数据三段长度只会相差 1 左右；放宽到 4 兼容其它分段版本。
        if (maxLen - minLen > 4) continue;
        final score =
            (lenA - average).abs() +
            (lenB - average).abs() +
            (lenC - average).abs();
        candidates.add((a: a, b: b, score: score));
      }
    }
    if (candidates.isEmpty) {
      throw const SourceException('章节图片数据分隔标记无效');
    }
    candidates.sort((x, y) => x.score.compareTo(y.score));
    for (final candidate in candidates) {
      final urls = _decodeApikkCandidate(middle, candidate.a, candidate.b);
      if (urls.isNotEmpty) return urls;
    }
    throw const SourceException('章节图片数据分隔标记无效');
  }

  List<int> _findAllOccurrences(String text, String pattern) {
    final out = <int>[];
    if (pattern.isEmpty) return out;
    var start = 0;
    while (start <= text.length - pattern.length) {
      final index = text.indexOf(pattern, start);
      if (index < 0) break;
      out.add(index);
      start = index + 1;
    }
    return out;
  }

  List<String> _decodeApikkCandidate(String middle, int a, int b) {
    try {
      final segA = middle.substring(0, a);
      final segB = middle.substring(a + 2, b);
      final segC = middle.substring(b + 3);
      final combined = segC + segA + segB;
      final chunks = <String>[];
      for (var start = 0; start < combined.length; start += 7) {
        var chunk = combined.substring(
          start,
          start + 7 > combined.length ? combined.length : start + 7,
        );
        if ((start ~/ 7) % 2 == 1) {
          chunk = chunk.split('').reversed.join();
        }
        chunks.add(chunk);
      }
      const altAlphabet =
          '_-9876543210abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';
      const stdAlphabet =
          'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
      final mapped = StringBuffer();
      for (final ch in chunks.join().split('')) {
        final idx = altAlphabet.indexOf(ch);
        if (idx < 0) return const [];
        mapped.write(stdAlphabet[idx]);
      }
      final raw = SourceUtils.decodeBase64Loose(
        mapped.toString(),
        urlsafe: true,
      );
      final dynamic payload = jsonDecode(utf8.decode(raw));
      final List<dynamic> rows;
      if (payload is List) {
        rows = payload;
      } else if (payload is Map && payload['images'] is List) {
        rows = payload['images'] as List;
      } else {
        return const [];
      }
      final parsed = <({int order, String url})>[];
      for (var i = 0; i < rows.length; i++) {
        final item = rows[i];
        String url = '';
        var order = i + 1;
        if (item is String) {
          url = item.trim();
        } else if (item is Map) {
          url = _stringValue(item['url'] ?? item['src']).trim();
          order = int.tryParse(_stringValue(item['order'])) ?? (i + 1);
        }
        if (url.isNotEmpty) parsed.add((order: order, url: url));
      }
      parsed.sort((x, y) => x.order.compareTo(y.order));
      return parsed.map((e) => e.url).toList();
    } catch (_) {
      return const [];
    }
  }

  /// 仅供单元测试验证 J7r 混淆分段解码。
  @visibleForTesting
  List<String> debugDecodeApikkImagePayload(String encoded) =>
      _decodeApikkImagePayload(encoded);

  List<String> _decodeApikkImages(Map<String, dynamic> spec, _FetchedDoc doc) {
    dynamic encoded = _jsonPath(doc.data, spec['path'] as String? ?? '');
    if (encoded is Map) encoded = encoded['images'];
    if (encoded is! String || encoded.trim().isEmpty) {
      throw const SourceException('章节图片数据缺失');
    }
    final paths = _decodeApikkImagePayload(encoded.trim());
    final hostsRaw = spec['hosts'];
    final hosts = hostsRaw is Map ? hostsRaw : const <dynamic, dynamic>{};
    final linePath = spec['linePath'];
    final line = linePath is String
        ? _stringValue(_jsonPath(doc.data, linePath)).trim()
        : '';
    var host = (hosts[line] ?? hosts['default'] ?? hosts[1] ?? '')
        .toString()
        .trim();
    host = host.replaceAll(RegExp(r'/+$'), '');
    final out = <String>[];
    for (final path in paths) {
      var url = path.trim();
      if (url.isEmpty) continue;
      if (url.startsWith('//')) {
        url = 'https:$url';
      } else if (!url.startsWith('http://') && !url.startsWith('https://')) {
        if (host.isEmpty) continue;
        url = '$host/${url.replaceAll(RegExp(r'^/+'), '')}';
      }
      if (SourceUtils.isHttpUrl(url) && !out.contains(url)) out.add(url);
    }
    if (out.isEmpty) throw const SourceException('章节图片列表为空');
    return out;
  }

  String _decodeJsString(String raw) {
    var s = raw.replaceAll(r"\'", "'");
    try {
      final decoded = jsonDecode('"' + s.replaceAll('"', r'\"') + '"');
      if (decoded is String) return decoded;
    } catch (_) {}
    final out = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      if (ch != '\\' || i + 1 >= s.length) {
        out.write(ch);
        continue;
      }
      final next = s[++i];
      if (next == 'u' && i + 4 < s.length) {
        final code = int.tryParse(s.substring(i + 1, i + 5), radix: 16);
        if (code != null) {
          out.writeCharCode(code);
          i += 4;
          continue;
        }
      }
      if (next == 'x' && i + 2 < s.length) {
        final code = int.tryParse(s.substring(i + 1, i + 3), radix: 16);
        if (code != null) {
          out.writeCharCode(code);
          i += 2;
          continue;
        }
      }
      switch (next) {
        case 'n':
          out.write('\n');
          break;
        case 'r':
          out.write('\r');
          break;
        case 't':
          out.write('\t');
          break;
        case 'b':
          out.write('\b');
          break;
        case 'f':
          out.write('\f');
          break;
        case '/':
          out.write('/');
          break;
        case '\\':
          out.write('\\');
          break;
        case "'":
          out.write("'");
          break;
        default:
          out.write(next);
      }
    }
    return out.toString();
  }

  Uint8List _hexToBytes(String hex) {
    final cleaned = hex.replaceAll(RegExp(r'\s+'), '');
    if (cleaned.isEmpty || cleaned.length.isOdd) {
      throw const SourceException('解密密钥格式无效');
    }
    final out = Uint8List(cleaned.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      final byte = int.tryParse(cleaned.substring(i * 2, i * 2 + 2), radix: 16);
      if (byte == null) throw const SourceException('解密密钥格式无效');
      out[i] = byte;
    }
    return out;
  }

  /// 从章节 HTML 中解密内嵌图片参数（AES-CBC / 打包 JS XOR Base64）。
  List<String> _decodeEmbeddedImages(
    Map<String, dynamic> spec,
    String text,
    String baseUrl,
  ) {
    final type = (spec['type'] as String? ?? '').toLowerCase();
    if (type == 'packed-xor-base64-json' || type == 'dumanwu-reader') {
      return _decodePackedXorBase64Json(spec, text, baseUrl);
    }
    if (type != 'aes-params-json') {
      throw SourceException('不支持的嵌入图片解码方式：$type');
    }
    final pattern = spec['pattern'] as String? ?? '';
    final match = RegExp(pattern, dotAll: true).firstMatch(text);
    if (match == null) throw const SourceException('章节页面缺少图片参数');
    final raw = match.group(1) ?? '';
    final decodedText = _decodeJsString(raw);
    final Uint8List blob;
    final dynamic data;
    try {
      blob = SourceUtils.decodeBase64Loose(decodedText);
      final keyUtf8 = spec['keyUtf8'] as String? ?? '';
      final key = keyUtf8.isNotEmpty
          ? Uint8List.fromList(utf8.encode(keyUtf8))
          : _hexToBytes(spec['keyHex'] as String? ?? '');
      final plain = SourceUtils.aesCbcDecrypt(key, blob);
      data = jsonDecode(utf8.decode(plain));
    } catch (e) {
      if (e is SourceException) rethrow;
      throw const SourceException('章节图片参数解密失败');
    }
    if (data is! Map) throw const SourceException('章节图片参数解析失败');
    final statusPath = spec['statusPath'] as String? ?? '';
    if (statusPath.isNotEmpty) {
      final status = _stringValue(data[statusPath]).trim().toLowerCase();
      final blocked = spec['blockedStatusValues'];
      if (blocked is List &&
          blocked.any(
            (value) => _stringValue(value).trim().toLowerCase() == status,
          )) {
        throw const SourceException('漫画已下架，无法获取章节图片');
      }
    }
    final imagesKey = spec['imagesPath'] as String? ?? 'chapter_images';
    final rawImages = data[imagesKey];
    if (rawImages is! List) throw const SourceException('章节图片列表为空');

    dynamic hostValue;
    final domainPath = spec['domainPath'] as String?;
    final hostsPath = spec['hostsPath'] as String?;
    if (domainPath != null && domainPath.isNotEmpty) {
      hostValue = data[domainPath];
    }
    if (hostValue == null || _stringValue(hostValue).trim().isEmpty) {
      if (hostsPath != null && hostsPath.isNotEmpty) {
        final hosts = data[hostsPath];
        if (hosts is List && hosts.isNotEmpty) {
          hostValue = hosts.first;
        } else if (hosts is String) {
          hostValue = hosts;
        }
      }
    }
    if (hostValue == null || _stringValue(hostValue).trim().isEmpty) {
      hostValue = data['cdnurl'];
    }
    final host = _stringValue(hostValue).trim().replaceAll(RegExp(r'/+$'), '');
    final base64Key = spec['base64Path'] as String? ?? 'images_base64';
    final useBase64 = data[base64Key] == true;
    final base64Mode =
        (spec['base64Mode'] as String? ?? 'decode').toLowerCase();
    final excludeRaw = spec['excludeContains'];
    final exclude = excludeRaw is List
        ? excludeRaw
              .map((e) => _stringValue(e).trim().toLowerCase())
              .where((e) => e.isNotEmpty)
              .toList()
        : const <String>[];
    final out = <String>[];
    for (final rawItem in rawImages) {
      var item = _stringValue(rawItem).trim();
      if (item.isEmpty) continue;
      final initiallyAbsolute =
          item.startsWith('http://') || item.startsWith('https://');
      if (useBase64 && !initiallyAbsolute) {
        if (base64Mode == 'encode') {
          // 好国漫等站点：接口返回相对路径，需 UTF-8 后 Base64 再拼图床域名。
          item = base64Encode(utf8.encode(item));
        } else {
          try {
            item = utf8.decode(SourceUtils.decodeBase64Loose(item)).trim();
          } catch (_) {
            continue;
          }
        }
        if (item.isEmpty) continue;
      }
      final lower = item.toLowerCase();
      if (lower.startsWith('data:') ||
          lower.startsWith('javascript:') ||
          lower.startsWith('mailto:')) {
        continue;
      }
      if (exclude.any(lower.contains)) continue;
      if (item.startsWith('//')) {
        item = 'https:$item';
      } else if (!item.startsWith('http://') && !item.startsWith('https://')) {
        if (host.isNotEmpty) {
          if (useBase64 && base64Mode == 'encode') {
            item = item.startsWith('/') ? '$host$item' : '$host/$item';
          } else {
            item = '$host/${item.replaceAll(RegExp(r'^/+'), '')}';
          }
        } else {
          item = SourceUtils.absoluteUrl(baseUrl, item) ?? item;
        }
      }
      if (SourceUtils.isHttpUrl(item) && !out.contains(item)) out.add(item);
    }
    if (out.isEmpty) throw const SourceException('章节图片列表为空');
    return out;
  }

  /// 解密读漫屋(mmlook)类章节：解包 eval(p,a,c,k,e,d) → 提取 __c0rst96
  /// → Base64 → 按 readerContainer data-id 选 XOR 密钥 → Base64 → JSON 图片列表。
  List<String> _decodePackedXorBase64Json(
    Map<String, dynamic> spec,
    String text,
    String baseUrl,
  ) {
    final readerPattern =
        spec['readerIdPattern'] as String? ??
        r'''readerContainer[^>]*data-id=["'](\d+)["']''';
    final readerMatch = RegExp(readerPattern, dotAll: true).firstMatch(text);
    if (readerMatch == null) {
      throw const SourceException('章节页面缺少阅读器标识');
    }
    final readerId = int.tryParse(readerMatch.group(1) ?? '');
    final keysRaw = spec['xorKeys'];
    if (readerId == null ||
        keysRaw is! List ||
        readerId < 0 ||
        readerId >= keysRaw.length) {
      throw const SourceException('章节阅读器密钥无效');
    }
    final key = utf8.encode(_stringValue(keysRaw[readerId]));
    if (key.isEmpty) throw const SourceException('章节阅读器密钥为空');

    var unlocked = text;
    try {
      unlocked = _unpackPackedJs(text);
    } catch (_) {
      // 兼容未压缩页面，直接在原始 HTML 中匹配。
    }
    final payloadPattern =
        spec['payloadPattern'] as String? ??
        r'''var\s+__c0rst96\s*=\s*["']([^"']+)["']''';
    final payloadMatch =
        RegExp(payloadPattern, dotAll: true).firstMatch(unlocked) ??
        RegExp(payloadPattern, dotAll: true).firstMatch(text);
    if (payloadMatch == null) {
      throw const SourceException('章节页面缺少图片数据');
    }

    try {
      final outer = SourceUtils.decodeBase64Loose(payloadMatch.group(1) ?? '');
      for (var i = 0; i < outer.length; i++) {
        outer[i] ^= key[i % key.length];
      }
      final inner = SourceUtils.decodeBase64Loose(utf8.decode(outer));
      final dynamic decoded = jsonDecode(utf8.decode(inner));
      if (decoded is! List) throw const FormatException('not a list');
      final excludeRaw = spec['excludeContains'];
      final exclude = excludeRaw is List
          ? excludeRaw
                .map((e) => _stringValue(e).trim().toLowerCase())
                .where((e) => e.isNotEmpty)
                .toList()
          : const <String>[];
      final out = <String>[];
      for (final raw in decoded) {
        var item = _stringValue(raw).trim();
        if (item.isEmpty) continue;
        if (item.startsWith('//')) item = 'https:$item';
        if (!item.startsWith('http://') && !item.startsWith('https://')) {
          item = SourceUtils.absoluteUrl(baseUrl, item) ?? item;
        }
        final lower = item.toLowerCase();
        if (!SourceUtils.isHttpUrl(item) ||
            lower.startsWith('data:') ||
            lower.startsWith('javascript:') ||
            lower.startsWith('mailto:')) {
          continue;
        }
        if (exclude.any(lower.contains)) continue;
        if (!out.contains(item)) out.add(item);
      }
      if (out.isEmpty) throw const SourceException('章节图片列表为空');
      return out;
    } catch (e) {
      if (e is SourceException) rethrow;
      throw const SourceException('章节图片数据解密失败');
    }
  }

  /// 解包 Dean Edwards JavaScript Packer（eval(function(p,a,c,k,e,d){...})）。
  String _unpackPackedJs(String html) {
    final match = RegExp(
      r'''eval\(function\(p,a,c,k,e,d\)\{[\s\S]*?\}\('([\s\S]*?)',(\d+),(\d+),'([\s\S]*?)'\.split\('\|'\),0,\{\}\)\)''',
    ).firstMatch(html);
    if (match == null) throw const FormatException('missing packed script');
    final source = _decodeJsString(match.group(1) ?? '');
    final radix = int.tryParse(match.group(2) ?? '') ?? 62;
    final count = int.tryParse(match.group(3) ?? '') ?? 0;
    final dictionary = _decodeJsString(match.group(4) ?? '').split('|');
    var unpacked = source;
    const chars = '0123456789abcdefghijklmnopqrstuvwxyz';
    String tokenFor(int index) {
      if (index == 0) return '0';
      var value = index;
      var token = '';
      while (value > 0) {
        final rem = value % radix;
        value ~/= radix;
        token =
            (rem > 35 ? String.fromCharCode(rem + 29) : chars[rem]) + token;
      }
      return token;
    }

    for (var i = count - 1; i >= 0; i--) {
      if (i < dictionary.length && dictionary[i].isNotEmpty) {
        final token = tokenFor(i);
        unpacked = unpacked.replaceAll(
          RegExp('\\b${RegExp.escape(token)}\\b'),
          dictionary[i],
        );
      }
    }
    return unpacked;
  }

  dynamic _jsonPath(dynamic root, String path) {
    final p = path.trim();
    if (p.isEmpty || p == '.' || p == r'$') return root;
    dynamic current = root;
    for (final segment in p.split('.')) {
      if (segment.isEmpty) continue;
      if (current is Map) {
        if (!current.containsKey(segment)) return null;
        current = current[segment];
      } else if (current is List) {
        final index = int.tryParse(segment);
        if (index == null || index < 0 || index >= current.length) return null;
        current = current[index];
      } else {
        return null;
      }
    }
    return current;
  }

  String _stringValue(dynamic v) {
    if (v == null) return '';
    if (v is String) return v;
    if (v is num || v is bool) return v.toString();
    return v.toString();
  }

  Iterable<Element> _queryAll(dynamic scope, String css) {
    if (scope is Document) return scope.querySelectorAll(css);
    if (scope is Element) return scope.querySelectorAll(css);
    return const [];
  }

  bool _matchesElement(Element el, Map<String, dynamic> filters) {
    final classContains = filters['classContains'];
    if (classContains is String &&
        classContains.isNotEmpty &&
        !SourceUtils.hasClassContaining(el, classContains)) {
      return false;
    }
    final classAll = filters['classContainsAll'];
    if (classAll is List) {
      for (final token in classAll) {
        if (token is String && !SourceUtils.hasClassContaining(el, token)) {
          return false;
        }
      }
    }
    final idPrefix = filters['idStartsWith'];
    if (idPrefix is String &&
        idPrefix.isNotEmpty &&
        !(el.id.startsWith(idPrefix))) {
      return false;
    }
    final attrEquals = filters['attrEquals'];
    if (attrEquals is Map) {
      for (final entry in attrEquals.entries) {
        if ((el.attributes[entry.key.toString()] ?? '') !=
            entry.value.toString()) {
          return false;
        }
      }
    }
    final attrContains = filters['attrContains'];
    if (attrContains is Map) {
      for (final entry in attrContains.entries) {
        final actual = el.attributes[entry.key.toString()] ?? '';
        if (!actual.contains(entry.value.toString())) return false;
      }
    }
    final attrNotExists = filters['attrNotExists'];
    if (attrNotExists is List) {
      for (final name in attrNotExists) {
        if (name is String && el.attributes.containsKey(name)) {
          return false;
        }
      }
    }
    final attrRegex = filters['attrRegex'];
    if (attrRegex is Map) {
      for (final entry in attrRegex.entries) {
        final actual = el.attributes[entry.key.toString()] ?? '';
        if (!RegExp(entry.value.toString()).hasMatch(actual)) return false;
      }
    }
    final href = el.attributes['href'] ?? '';
    final hrefAny = filters['hrefRegexAny'];
    if (hrefAny is List && hrefAny.isNotEmpty) {
      var matched = false;
      for (final pattern in hrefAny) {
        if (pattern is String && RegExp(pattern).hasMatch(href)) {
          matched = true;
          break;
        }
      }
      if (!matched) return false;
    }
    final hrefNot = filters['hrefNotRegex'];
    if (hrefNot is String &&
        hrefNot.isNotEmpty &&
        RegExp(hrefNot).hasMatch(href)) {
      return false;
    }
    if (hrefNot is List) {
      for (final pattern in hrefNot) {
        if (pattern is String &&
            pattern.isNotEmpty &&
            RegExp(pattern).hasMatch(href)) {
          return false;
        }
      }
    }
    final text = SourceUtils.normalizeSpace(el.text);
    final textNotIn = filters['textNotIn'];
    if (textNotIn is List) {
      for (final v in textNotIn) {
        if (v is String && text == v) return false;
      }
    }
    final textRegex = filters['textRegex'];
    if (textRegex is String &&
        textRegex.isNotEmpty &&
        !RegExp(textRegex).hasMatch(text)) {
      return false;
    }
    final textNotRegex = filters['textNotRegex'];
    if (textNotRegex is String &&
        textNotRegex.isNotEmpty &&
        RegExp(textNotRegex).hasMatch(text)) {
      return false;
    }
    return true;
  }

  Iterable<Element> _selectElements(dynamic scope, dynamic spec) {
    if (spec == null) return const [];
    if (spec is String) {
      return _queryAll(scope, spec);
    }
    if (spec is! Map) return const [];
    final map = Map<String, dynamic>.from(spec);

    final fallbacks = map['fallbacks'];
    if (fallbacks is List) {
      for (final fb in fallbacks) {
        final res = _selectElements(scope, fb).toList();
        if (res.isNotEmpty) return res;
      }
      return const [];
    }

    final containerSpec = map['container'];
    if (containerSpec != null) {
      final containers = _selectElements(scope, containerSpec);
      final childSpec = Map<String, dynamic>.from(map)..remove('container');
      final out = <Element>[];
      final seen = <Element>{};
      for (final c in containers) {
        for (final e in _selectElements(c, childSpec)) {
          if (seen.add(e)) out.add(e);
        }
      }
      return out;
    }

    final css = map['css'] as String?;
    Iterable<Element> candidates;
    if (css != null && css.trim().isNotEmpty) {
      candidates = _queryAll(scope, css);
    } else if (scope is Element) {
      candidates = [scope];
    } else {
      candidates = const [];
    }

    final out = <Element>[];
    for (final e in candidates) {
      if (_matchesElement(e, map)) out.add(e);
    }
    return out;
  }

  List<dynamic> _extractItems(_FetchedDoc doc, dynamic itemsSpec, _Ctx ctx) {
    if (doc.json) {
      String? path;
      if (itemsSpec is String) {
        path = itemsSpec;
      } else if (itemsSpec is Map && itemsSpec['path'] is String) {
        path = itemsSpec['path'] as String;
      }
      if (path == null || path.isEmpty) return const [];
      final v = _jsonPath(doc.data, path);
      if (v is List) return v;
      return const [];
    }
    final elements = _selectElements(doc.document, itemsSpec);
    return elements.cast<dynamic>().toList();
  }

  String _evaluateField(
    dynamic spec,
    dynamic scope,
    _Ctx ctx, {
    required bool listMode,
  }) {
    if (spec == null) return '';
    if (spec is String) {
      if (ctx.json) {
        final v = _jsonPath(scope, spec);
        final s = _stringValue(v).trim();
        return s;
      }
      final els = _queryAll(scope, spec);
      if (els.isEmpty) return '';
      return SourceUtils.normalizeSpace(els.first.text);
    }
    if (spec is! Map) return '';
    final map = Map<String, dynamic>.from(spec);

    final fallbacks = map['fallbacks'];
    if (fallbacks is List) {
      // 主选择器失败时才走 fallbacks；主配置里的 default 不能提前短路，
      // 否则像“跳过 h1 的作品详情后再取 h2 标题”会直接返回 default。
      final primary = Map<String, dynamic>.from(map)
        ..remove('fallbacks')
        ..remove('default');
      const selectorKeys = [
        'path',
        'css',
        'attr',
        'attrs',
        'text',
        'classContains',
        'classContainsAll',
        'idStartsWith',
        'attrRegex',
        'attrContains',
        'attrEquals',
        'textRegex',
        'textNotRegex',
      ];
      final hasPrimary = primary.keys.any(selectorKeys.contains);
      if (hasPrimary) {
        final v = _evaluateField(primary, scope, ctx, listMode: listMode);
        if (v.isNotEmpty) return v;
      }
      final shared = <String, dynamic>{};
      for (final k in const [
        'prefix',
        'suffix',
        'absolute',
        'excludeContains',
        'skipValues',
        'skipRegex',
        'rejectRegex',
        'regex',
        'regexGroup',
        'replace',
        'removePrefixRegex',
        'removeRegex',
        'splitRegex',
        'trim',
      ]) {
        if (map.containsKey(k)) shared[k] = map[k];
      }
      for (final fb in fallbacks) {
        final fv = _evaluateField(fb, scope, ctx, listMode: listMode);
        if (fv.isEmpty) continue;
        if (shared.isEmpty) return fv;
        final processed = _transformValue(fv, shared, ctx);
        if (processed != null && processed.isNotEmpty) return processed;
      }
      final def = map['default'];
      if (def is String && def.isNotEmpty) return _render(def, ctx.vars);
      return '';
    }

    final candidates = <String>[];

    if (ctx.json && map['path'] is String) {
      final value = _jsonPath(scope, map['path'] as String);
      if (map['list'] == 'tags' || map['split'] != null) {
        // list 字段由 _evaluateList 处理；字符串路径下若为数组，取首个非空。
        if (value is List) {
          for (final it in value) {
            final s = _stringValue(it).trim();
            if (s.isNotEmpty) candidates.add(s);
          }
        } else if (value != null) {
          candidates.add(_stringValue(value));
        }
      } else if (value != null) {
        candidates.add(_stringValue(value));
      }
    } else if (ctx.json && map['list'] == true) {
      final value = _jsonPath(scope, map['path'] as String? ?? '');
      if (value is List) {
        for (final it in value) {
          final s = _stringValue(it).trim();
          if (s.isNotEmpty) candidates.add(s);
        }
      }
    } else if (!ctx.json || map['css'] != null || map['attr'] != null) {
      // HTML 元素解析
      Iterable<Element> elements;
      if (ctx.json) {
        elements = const [];
      } else if (map['css'] != null ||
          map['classContains'] != null ||
          map['classContainsAll'] != null ||
          map['idStartsWith'] != null ||
          map['attrRegex'] != null ||
          map['attrContains'] != null ||
          map['textRegex'] != null ||
          map['textNotRegex'] != null ||
          map['attrEquals'] != null) {
        elements = _selectElements(scope, map);
      } else if (scope is Element) {
        elements = [scope];
      } else {
        elements = const [];
      }
      for (final el in elements) {
        final attrs = map['attrs'];
        if (attrs is List) {
          for (final a in attrs) {
            if (a is String) {
              final raw = el.attributes[a]?.trim() ?? '';
              if (raw.isNotEmpty) candidates.add(raw);
            }
          }
        } else if (map['attr'] is String) {
          final raw = el.attributes[map['attr'] as String]?.trim() ?? '';
          if (raw.isNotEmpty) candidates.add(raw);
        } else {
          final raw = SourceUtils.normalizeSpace(el.text);
          if (raw.isNotEmpty) candidates.add(raw);
        }
      }
    }

    for (final raw in candidates) {
      final processed = _transformValue(raw, map, ctx);
      if (processed != null) return processed;
    }
    final def = map['default'];
    if (def is String && def.isNotEmpty) {
      return _render(def, ctx.vars);
    }
    return '';
  }

  List<String> _evaluateList(dynamic spec, dynamic scope, _Ctx ctx) {
    if (spec == null) return const [];
    final out = <String>[];
    final seen = <String>{};

    void addValue(String raw, Map<String, dynamic> map) {
      final processed = _transformValue(raw, map, ctx);
      if (processed != null && processed.isNotEmpty && seen.add(processed)) {
        out.add(processed);
      }
    }

    if (spec is String) {
      if (ctx.json) {
        final v = _jsonPath(scope, spec);
        if (v is List) {
          for (final it in v) {
            addValue(_stringValue(it), const {});
          }
        } else if (v is String && v.trim().isNotEmpty) {
          for (final part in v.split(RegExp(r'[,，、]'))) {
            addValue(part, const {});
          }
        }
      }
      return out;
    }
    if (spec is! Map) return out;
    final map = Map<String, dynamic>.from(spec);
    final fallbacks = map['fallbacks'];
    if (fallbacks is List) {
      final primary = Map<String, dynamic>.from(map)..remove('fallbacks');
      final v = _evaluateList(primary, scope, ctx);
      if (v.isNotEmpty) return v;
      for (final fb in fallbacks) {
        final fv = _evaluateList(fb, scope, ctx);
        if (fv.isNotEmpty) return fv;
      }
      return out;
    }

    if (ctx.json && map['path'] is String) {
      final value = _jsonPath(scope, map['path'] as String);
      if (value is List) {
        for (final it in value) {
          addValue(_stringValue(it), map);
        }
      } else if (value is String) {
        final splitPattern = map['split'] as String? ?? r'[,，、]';
        for (final part in value.split(RegExp(splitPattern))) {
          addValue(part, map);
        }
      }
      return out;
    }

    // HTML 列表
    final elements = _selectElements(scope, map);
    for (final el in elements) {
      final attrs = map['attrs'];
      if (attrs is List) {
        for (final a in attrs) {
          if (a is String) addValue(el.attributes[a] ?? '', map);
        }
      } else if (map['attr'] is String) {
        addValue(el.attributes[map['attr'] as String] ?? '', map);
      } else {
        addValue(SourceUtils.normalizeSpace(el.text), map);
      }
    }
    return out;
  }

  String? _transformValue(String raw, Map<String, dynamic> spec, _Ctx ctx) {
    var s = raw.trim();
    if (s.isEmpty) return null;
    final hasAttr = spec['attr'] is String || spec['attrs'] is List;
    if (!hasAttr) s = SourceUtils.normalizeSpace(s);

      final prefix = spec['prefix'];
      if (prefix is String && prefix.isNotEmpty) {
        s = _render(prefix, ctx.vars) + s;
      }
      final suffix = spec['suffix'];
      if (suffix is String && suffix.isNotEmpty) {
        s = s + _render(suffix, ctx.vars);
      }
      if (spec['absolute'] == true) {
      final resolved = SourceUtils.absoluteUrl(ctx.baseUrl, s);
      if (resolved == null) return null;
      s = resolved;
    }
    final excludeContains = spec['excludeContains'];
    if (excludeContains is List) {
      final lower = s.toLowerCase();
      for (final token in excludeContains) {
        if (token is String &&
            token.isNotEmpty &&
            lower.contains(token.toLowerCase())) {
          return null;
        }
      }
    }
    final skipValues = spec['skipValues'];
    if (skipValues is List) {
      final lower = s.toLowerCase();
      for (final v in skipValues) {
        if (v is String && v.toLowerCase() == lower) return null;
      }
    }
    final skipRegex = spec['skipRegex'] ?? spec['rejectRegex'];
    if (skipRegex is String &&
        skipRegex.isNotEmpty &&
        RegExp(skipRegex).hasMatch(s)) {
      return null;
    }
    final regex = spec['regex'];
    if (regex is String && regex.isNotEmpty) {
      final m = RegExp(regex, dotAll: true).firstMatch(s);
      if (m == null) return null;
      final group = (spec['regexGroup'] as num?)?.toInt() ?? 0;
      s = group <= m.groupCount ? (m.group(group) ?? '') : (m.group(0) ?? '');
      if (s.trim().isEmpty) return null;
      s = s.trim();
    }
    final replaces = spec['replace'];
    if (replaces is List) {
      for (final r in replaces) {
        if (r is Map && r['pattern'] is String) {
          s = s.replaceAll(
            RegExp(r['pattern'] as String),
            r['with']?.toString() ?? '',
          );
        }
      }
    }
    final removePrefix = spec['removePrefixRegex'];
    if (removePrefix is String && removePrefix.isNotEmpty) {
      s = s.replaceFirst(RegExp(removePrefix), '').trim();
    }
    final removeRegex = spec['removeRegex'];
    if (removeRegex is String && removeRegex.isNotEmpty) {
      s = s.replaceAll(RegExp(removeRegex), '').trim();
    }
    final splitRegex = spec['splitRegex'];
    if (splitRegex is String && splitRegex.isNotEmpty) {
      s = s.split(RegExp(splitRegex)).first.trim();
    }
    if (spec['trim'] != false) s = s.trim();
    if (s.isEmpty) return null;
    return s;
  }

  String _resolveField(dynamic spec, dynamic scope, _Ctx ctx) {
    final v = _evaluateField(spec, scope, ctx, listMode: false);
    if (v.isNotEmpty) return v;
    if (spec is Map) {
      final def = spec['default'];
      if (def is String && def.isNotEmpty) {
        return _render(def, ctx.vars);
      }
    }
    return '';
  }

  bool _truthy(dynamic v) {
    if (v == null) return false;
    if (v is bool) return v;
    if (v is num) return v != 0;
    if (v is String) {
      final t = v.trim().toLowerCase();
      return t.isNotEmpty && t != '0' && t != 'false';
    }
    return true;
  }

  bool _evalLocked(dynamic spec, dynamic item, _Ctx ctx) {
    if (spec == null) return false;
    if (spec is bool) return spec;
    if (spec is! Map) return false;
    final map = Map<String, dynamic>.from(spec);
    final any = map['any'];
    if (any is List) {
      for (final c in any) {
        if (_evalLocked(c, item, ctx)) return true;
      }
      return false;
    }
    final all = map['all'];
    if (all is List) {
      for (final c in all) {
        if (!_evalLocked(c, item, ctx)) return false;
      }
      return true;
    }
    dynamic value;
    if (map['path'] is String && ctx.json) {
      value = _jsonPath(item, map['path'] as String);
    }
    if (map['truthy'] != null) {
      final expected = map['truthy'] is bool ? map['truthy'] as bool : true;
      return _truthy(value) == expected;
    }
    if (map.containsKey('equals')) {
      final target = map['equals'];
      if (target is num) {
        final n = num.tryParse(_stringValue(value));
        return n != null && n == target;
      }
      if (target is bool) return _truthy(value) == target;
      return _stringValue(value) == target.toString();
    }
    if (map.containsKey('greaterThan')) {
      final n = num.tryParse(_stringValue(value));
      final t = num.tryParse(map['greaterThan'].toString());
      return n != null && t != null && n > t;
    }
    if (map.containsKey('lessThan')) {
      final n = num.tryParse(_stringValue(value));
      final t = num.tryParse(map['lessThan'].toString());
      return n != null && t != null && n < t;
    }
    return false;
  }

  Map<String, dynamic> _searchFields() {
    final raw = script.search['fields'];
    return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
  }

  List<SourceComicSummary> _parseSummaryList(
    _FetchedDoc doc,
    Map<String, dynamic> cfg,
    Map<String, String> vars, {
    Map<String, dynamic>? fallbackFields,
  }) {
    final ctx = _Ctx(vars, doc.url, json: doc.json);
    final rawItems = _extractItems(doc, cfg['items'], ctx);
    final fieldsRaw = cfg['fields'] ?? fallbackFields;
    final fields = fieldsRaw is Map
        ? Map<String, dynamic>.from(fieldsRaw)
        : <String, dynamic>{};
    final result = <SourceComicSummary>[];
    final seenIds = <String>{};
    for (final item in rawItems) {
      final idValue = _resolveField(fields['id'], item, ctx);
      if (idValue.isEmpty || !seenIds.add(idValue)) continue;
      final titleValue = _resolveField(fields['title'], item, ctx);
      if (titleValue.isEmpty) continue;
      result.add(
        SourceComicSummary(
          id: idValue,
          title: titleValue,
          author: _resolveField(fields['author'], item, ctx),
          coverUrl: _resolveField(fields['coverUrl'], item, ctx),
          description: _resolveField(fields['description'], item, ctx),
          tags: _evaluateList(fields['tags'], item, ctx),
        ),
      );
    }
    return result;
  }

  @override
  Future<List<SourceComicSummary>> search(String keyword) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final searchCfg = script.search;
    final requestSpec = searchCfg['request'];
    if (requestSpec is! Map) {
      throw const SourceScriptException('search.request 配置缺失');
    }
    final vars = <String, String>{
      'base': script.baseUrl,
      'keyword': kw,
      'keywordUrl': Uri.encodeQueryComponent(kw),
    };
    final doc = await _fetchDoc(Map<String, dynamic>.from(requestSpec), vars);
    return _parseSummaryList(
      doc,
      searchCfg,
      vars,
      fallbackFields: _searchFields(),
    );
  }

  @override
  Future<List<SourceComicSummary>> fetchCategory(
    String categoryId, {
    int page = 1,
  }) async {
    final categoryCfg = script.categoryConfig;
    final rawCategories = script.data['categories'];
    Map<String, dynamic>? category;
    if (rawCategories is List) {
      for (final item in rawCategories) {
        if (item is Map && item['id']?.toString() == categoryId) {
          category = Map<String, dynamic>.from(item);
          break;
        }
      }
    }
    if (categoryCfg == null || category == null) return const [];
    final requestRaw = categoryCfg['request'];
    if (requestRaw is! Map) {
      throw const SourceScriptException('category.request 配置缺失');
    }
    final p = page < 1 ? 1 : page;
    final vars = <String, String>{
      'base': script.baseUrl,
      'page': '$p',
      'categoryId': categoryId,
      'categoryName': (category['name'] ?? categoryId).toString(),
      'categoryTag': (category['tag'] ?? categoryId).toString(),
    };
    final rawUrl = category['url'];
    if (rawUrl is String && rawUrl.isNotEmpty) {
      vars['categoryUrl'] = _render(rawUrl, vars);
    }
    final requestSpec = Map<String, dynamic>.from(requestRaw);
    final pageUrl = category['pageUrl'];
    if (p > 1 && pageUrl is String && pageUrl.isNotEmpty) {
      requestSpec['url'] = pageUrl;
    }
    final doc = await _fetchDoc(requestSpec, vars);
    return _parseSummaryList(
      doc,
      categoryCfg,
      vars,
      fallbackFields: _searchFields(),
    );
  }

  @override
  Future<List<SourceComicSummary>> fetchRecommendations() async {
    final homeCfg = script.homeConfig;
    if (homeCfg == null) {
      final cats = script.categoryList;
      if (cats.isNotEmpty && script.categoryConfig != null) {
        return fetchCategory(cats.first.id);
      }
      return const [];
    }
    final requestRaw = homeCfg['request'];
    if (requestRaw is! Map) return const [];
    final vars = <String, String>{
      'base': script.baseUrl,
      'page': '1',
      'categoryId': script.categoryList.isNotEmpty
          ? script.categoryList.first.id
          : '',
    };
    final doc = await _fetchDoc(Map<String, dynamic>.from(requestRaw), vars);
    return _parseSummaryList(
      doc,
      homeCfg,
      vars,
      fallbackFields: _searchFields(),
    );
  }

  @override
  Future<int?> measureLatency() async {
    final cfg = script.speedTestConfig;
    final sw = Stopwatch()..start();
    try {
      final requestRaw = cfg?['request'];
      final requestSpec = requestRaw is Map
          ? Map<String, dynamic>.from(requestRaw)
          : <String, dynamic>{'url': '{{base}}', 'format': 'html'};
      if (cfg?['url'] is String) requestSpec['url'] = cfg!['url'];
      final vars = <String, String>{
        'base': script.baseUrl,
        'page': '1',
        'keyword': '3D',
        'keywordUrl': '3D',
      };
      final rendered = _render(
        requestSpec['url'] as String? ?? '{{base}}',
        vars,
      );
      final url = SourceUtils.absoluteUrl(script.baseUrl, rendered) ?? rendered;
      final headers = _requestHeaders(requestSpec);
      final timeout = ((cfg?['timeoutSeconds'] as num?)?.toInt() ?? 8).clamp(
        3,
        15,
      );
      final resp = await _sendWithRetry(
        url,
        headers,
        timeoutSec: timeout,
        retries: 0,
      );
      sw.stop();
      if (resp.statusCode >= 200 && resp.statusCode < 500) {
        return sw.elapsedMilliseconds;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<SourceComicDetail> getDetail(String comicId) async {
    final id = comicId.trim();
    if (id.isEmpty) throw const SourceException('漫画 ID 不能为空');
    final detailCfg = script.detail;
    final vars = <String, String>{
      'base': script.baseUrl,
      'id': id,
      'comicId': id,
    };

    _FetchedDoc infoDoc;
    final infoReq = detailCfg['infoRequest'];
    final singleReq = detailCfg['request'];
    if (infoReq is Map) {
      infoDoc = await _fetchDoc(Map<String, dynamic>.from(infoReq), vars);
    } else if (singleReq is Map) {
      infoDoc = await _fetchDoc(Map<String, dynamic>.from(singleReq), vars);
    } else {
      throw const SourceScriptException('detail.request 配置缺失');
    }

    final detailVars = Map<String, String>.from(vars);
    final extractVars = detailCfg['extractVars'];
    if (extractVars is Map) {
      _extractVarsFromText(extractVars, infoDoc.text, detailVars);
    }

    _FetchedDoc chaptersDoc;
    final chaptersReq = detailCfg['chaptersRequest'];
    if (chaptersReq is Map) {
      chaptersDoc = await _fetchDoc(
        Map<String, dynamic>.from(chaptersReq),
        detailVars,
      );
    } else {
      chaptersDoc = infoDoc;
    }

    final infoCtx = _Ctx(detailVars, infoDoc.url, json: infoDoc.json);
    final fieldsRaw = detailCfg['fields'];
    final fields = fieldsRaw is Map
        ? Map<String, dynamic>.from(fieldsRaw)
        : <String, dynamic>{};
    final infoScope = _scope(infoDoc);
    var title = _resolveField(fields['title'], infoScope, infoCtx);
    if (title.isEmpty) title = '漫画';
    final author = _resolveField(fields['author'], infoScope, infoCtx);
    final coverUrl = _resolveField(fields['coverUrl'], infoScope, infoCtx);
    final description = _resolveField(
      fields['description'],
      infoScope,
      infoCtx,
    );
    final tags = _evaluateList(fields['tags'], infoScope, infoCtx);

    final chaptersCfgRaw = detailCfg['chapters'];
    final chapters = <SourceChapter>[];
    if (chaptersCfgRaw is Map) {
      final chaptersCfg = Map<String, dynamic>.from(chaptersCfgRaw);
      final chCtx = _Ctx(detailVars, chaptersDoc.url, json: chaptersDoc.json);
      var rawItems = _extractItems(chaptersDoc, chaptersCfg['items'], chCtx);

      final sortSpec = chaptersCfg['sort'];
      if (sortSpec is Map && rawItems.length > 1) {
        final descending =
            (sortSpec['order'] as String? ?? 'asc').toLowerCase() == 'desc';
        final indexed = <({int pos, dynamic item})>[];
        for (var i = 0; i < rawItems.length; i++) {
          indexed.add((pos: i, item: rawItems[i]));
        }
        if (chaptersDoc.json) {
          final path = sortSpec['path'] as String? ?? '';
          indexed.sort((a, b) {
            final av = _jsonPath(a.item, path);
            final bv = _jsonPath(b.item, path);
            int cmp;
            final an = num.tryParse(_stringValue(av));
            final bn = num.tryParse(_stringValue(bv));
            if (an != null && bn != null) {
              cmp = an.compareTo(bn);
            } else {
              cmp = _stringValue(av).compareTo(_stringValue(bv));
            }
            if (cmp == 0) cmp = a.pos.compareTo(b.pos);
            return descending ? -cmp : cmp;
          });
        } else {
          final attr = sortSpec['attr'] as String? ?? 'href';
          final pattern = sortSpec['regex'] as String? ?? '';
          final group = (sortSpec['group'] as num?)?.toInt() ?? 1;
          String sortKey(dynamic item) {
            if (item is! Element) return '';
            var value = item.attributes[attr] ?? '';
            if (pattern.isNotEmpty) {
              final match = RegExp(pattern, dotAll: true).firstMatch(value);
              if (match == null) return '';
              value = group >= 0 && group <= match.groupCount
                  ? (match.group(group) ?? '')
                  : (match.group(0) ?? '');
            }
            return value.trim();
          }

          indexed.sort((a, b) {
            final av = sortKey(a.item);
            final bv = sortKey(b.item);
            int cmp;
            final an = num.tryParse(av);
            final bn = num.tryParse(bv);
            if (an != null && bn != null) {
              cmp = an.compareTo(bn);
            } else {
              cmp = av.compareTo(bv);
            }
            if (cmp == 0) cmp = a.pos.compareTo(b.pos);
            return descending ? -cmp : cmp;
          });
        }
        rawItems = indexed.map((e) => e.item).toList();
      }

      final revPattern = chaptersCfg['reverseWhenDetailUrlMatches'];
      if (revPattern is String &&
          revPattern.isNotEmpty &&
          rawItems.length > 1 &&
          RegExp(revPattern).hasMatch(infoDoc.url)) {
        rawItems = rawItems.reversed.toList();
      }

      final chFieldsRaw = chaptersCfg['fields'];
      final chFields = chFieldsRaw is Map
          ? Map<String, dynamic>.from(chFieldsRaw)
          : <String, dynamic>{};
      final seenChapterIds = <String>{};
      for (var i = 0; i < rawItems.length; i++) {
        final item = rawItems[i];
        final itemVars = Map<String, String>.from(detailVars)
          ..['index'] = '${chapters.length + 1}'
          ..['page'] = '1';
        final itemCtx = _Ctx(itemVars, chaptersDoc.url, json: chaptersDoc.json);
        final chId = _resolveField(chFields['id'], item, itemCtx);
        if (chId.isEmpty || !seenChapterIds.add(chId)) continue;
        var chTitle = _resolveField(chFields['title'], item, itemCtx);
        if (chTitle.isEmpty) chTitle = '第${chapters.length + 1}话';
        final locked = _evalLocked(chFields['locked'], item, itemCtx);
        final imageCount =
            int.tryParse(
              _resolveField(chFields['imageCount'], item, itemCtx),
            ) ??
            0;
        chapters.add(
          SourceChapter(
            id: chId,
            title: chTitle,
            index: chapters.length + 1,
            locked: locked,
            imageCount: imageCount,
          ),
        );
      }
    }

    final moreRaw = detailCfg['moreChapters'];
    if (moreRaw is Map) {
      final moreCfg = Map<String, dynamic>.from(moreRaw);
      final moreReqRaw = moreCfg['request'];
      if (moreReqRaw is Map) {
        final moreDoc = await _fetchDoc(
          Map<String, dynamic>.from(moreReqRaw),
          detailVars,
        );
        final moreCtx = _Ctx(detailVars, moreDoc.url, json: moreDoc.json);
        final moreItems = _extractItems(moreDoc, moreCfg['items'], moreCtx);
        final moreFieldsRaw = moreCfg['fields'];
        final moreFields = moreFieldsRaw is Map
            ? Map<String, dynamic>.from(moreFieldsRaw)
            : <String, dynamic>{};
        final seenChapterIds = chapters.map((c) => c.id).toSet();
        for (final item in moreItems) {
          final chId = _resolveField(moreFields['id'], item, moreCtx);
          if (chId.isEmpty || !seenChapterIds.add(chId)) continue;
          var chTitle = _resolveField(moreFields['title'], item, moreCtx);
          if (chTitle.isEmpty) chTitle = '第${chapters.length + 1}话';
          chapters.add(
            SourceChapter(
              id: chId,
              title: chTitle,
              index: chapters.length + 1,
              locked: _evalLocked(moreFields['locked'], item, moreCtx),
              imageCount:
                  int.tryParse(
                    _resolveField(moreFields['imageCount'], item, moreCtx),
                  ) ??
                  0,
            ),
          );
        }
      }
    }

    if (chaptersCfgRaw is Map &&
        chaptersCfgRaw['reverseMerged'] == true &&
        chapters.length > 1) {
      final reversed = chapters.reversed.toList();
      chapters
        ..clear()
        ..addAll([
          for (var i = 0; i < reversed.length; i++)
            SourceChapter(
              id: reversed[i].id,
              title: reversed[i].title,
              index: i + 1,
              locked: reversed[i].locked,
              imageCount: reversed[i].imageCount,
            ),
        ]);
    }

    return SourceComicDetail(
      id: id,
      title: title,
      author: author,
      coverUrl: coverUrl,
      description: description,
      tags: tags,
      chapters: chapters,
    );
  }

  @override
  Future<List<SourceImage>> getChapterImages(String chapterId) async {
    final id = chapterId.trim();
    if (id.isEmpty) throw const SourceException('章节 ID 不能为空');
    final imagesCfg = script.images;
    final requestRaw = imagesCfg['request'];
    if (requestRaw is! Map) {
      throw const SourceScriptException('images.request 配置缺失');
    }
    final requestSpec = Map<String, dynamic>.from(requestRaw);
    final fieldsRaw = imagesCfg['fields'];
    final fields = fieldsRaw is Map
        ? Map<String, dynamic>.from(fieldsRaw)
        : <String, dynamic>{};
    final pagination = imagesCfg['pagination'];
    final maxPages = pagination is Map
        ? ((pagination['maxPages'] as num?)?.toInt() ?? 200)
        : 1;
    final followRedirect = imagesCfg['followRedirect'];
    final extractVars = imagesCfg['extractVars'];
    final apiRequestRaw = imagesCfg['apiRequest'];
    final decodeRaw = imagesCfg['decode'];
    final embeddedRaw = imagesCfg['embedded'];
    final result = <SourceImage>[];
    final seen = <String>{};

    var page = 1;
    while (true) {
      final vars = <String, String>{
        'base': script.baseUrl,
        'id': id,
        'chapterId': id,
        'page': '$page',
        'index': '$page',
      };
      var doc = await _fetchDoc(requestSpec, vars);

      if (followRedirect is Map && !doc.json) {
        final regexStr = followRedirect['regex'] as String?;
        final maxHops = (followRedirect['maxHops'] as num?)?.toInt() ?? 3;
        if (regexStr != null && regexStr.isNotEmpty) {
          for (var hop = 0; hop < maxHops; hop++) {
            final m = RegExp(regexStr, dotAll: true).firstMatch(doc.text);
            if (m == null) break;
            final next = SourceUtils.absoluteUrl(doc.url, m.group(1));
            if (next == null || next == doc.url) break;
            doc = await _fetchDoc(requestSpec, vars, overrideUrl: next);
          }
        }
      }

      final pageVars = Map<String, String>.from(vars);
      if (extractVars is Map && !doc.json) {
        _extractVarsFromText(extractVars, doc.text, pageVars);
      }

      if (embeddedRaw is Map) {
        final urls = _decodeEmbeddedImages(
          Map<String, dynamic>.from(embeddedRaw),
          doc.text,
          doc.url,
        );
        for (final url in urls) {
          if (seen.add(url)) result.add(SourceImage(url: url));
        }
        break;
      }

      if (apiRequestRaw is Map) {
        doc = await _fetchDoc(
          Map<String, dynamic>.from(apiRequestRaw),
          pageVars,
        );
      }

      if (decodeRaw is Map) {
        final type = (decodeRaw['type'] as String? ?? '').toLowerCase();
        if (type != 'apikk-image-payload') {
          throw SourceException('不支持的章节图片解码方式：$type');
        }
        final urls = _decodeApikkImages(
          Map<String, dynamic>.from(decodeRaw),
          doc,
        );
        for (final url in urls) {
          if (seen.add(url)) result.add(SourceImage(url: url));
        }
        break;
      }

      final ctx = _Ctx(pageVars, doc.url, json: doc.json);
      final rawItems = _extractItems(doc, imagesCfg['items'], ctx);
      for (final item in rawItems) {
        final url = _resolveField(fields['url'], item, ctx);
        if (url.isEmpty || !SourceUtils.isHttpUrl(url) || !seen.add(url)) {
          continue;
        }
        final w = int.tryParse(_resolveField(fields['width'], item, ctx)) ?? 0;
        final h = int.tryParse(_resolveField(fields['height'], item, ctx)) ?? 0;
        result.add(SourceImage(url: url, width: w, height: h));
      }

      if (pagination is! Map) break;
      var totalPages = 1;
      if (doc.json) {
        final tp = _jsonPath(
          doc.data,
          pagination['totalPagesPath'] as String? ?? '',
        );
        totalPages = int.tryParse(_stringValue(tp)) ?? 1;
      }
      if (rawItems.isEmpty || page >= totalPages || page >= maxPages) break;
      page++;
    }
    return result;
  }

  List<String> _imageCandidateUrls(String url) {
    final abs = SourceUtils.absoluteUrl(script.baseUrl, url);
    if (abs == null) return const [];
    final candidates = <String>[abs];
    final fallbacks = script.data['imageHostFallbacks'];
    if (fallbacks is List) {
      final sourceUri = Uri.tryParse(abs);
      if (sourceUri != null) {
        for (final rawHost in fallbacks) {
          if (rawHost is! String || rawHost.trim().isEmpty) continue;
          final host = rawHost.trim();
          try {
            final target = Uri.parse(host);
            if (target.scheme != 'http' && target.scheme != 'https') continue;
            final replaced = sourceUri.replace(
              scheme: target.scheme,
              host: target.host,
              port: target.hasPort ? target.port : null,
            );
            final candidate = replaced.toString();
            if (!candidates.contains(candidate)) candidates.add(candidate);
          } catch (_) {}
        }
      }
    }
    return candidates;
  }

  @override
  Future<Uint8List> fetchImageBytes(String url) async {
    final candidates = _imageCandidateUrls(url);
    if (candidates.isEmpty) throw const SourceException('图片地址无效');
    Object? lastError;
    for (final candidate in candidates) {
      try {
        final resp = await _sendWithRetry(
          candidate,
          imageHeaders,
          timeoutSec: script.timeoutSeconds,
          retries: 0,
        );
        final bytes = resp.bodyBytes;
        if (bytes.isEmpty) throw const SourceException('图片内容为空');
        final decrypt = script.imageDecrypt;
        if (decrypt == null) return bytes;
        final type = (decrypt['type'] as String? ?? 'aes-cbc').toLowerCase();
        if (type != 'aes-cbc') {
          throw SourceException('不支持的图片解密方式：$type');
        }
        final plainPass = decrypt['plainPassThrough'] == true;
        if (plainPass && SourceUtils.hasImageMagic(bytes)) return bytes;
        Uint8List key;
        final keyUtf8 = decrypt['keyUtf8'];
        final keyBase64 = decrypt['keyBase64'];
        if (keyUtf8 is String && keyUtf8.isNotEmpty) {
          key = Uint8List.fromList(utf8.encode(keyUtf8));
        } else if (keyBase64 is String && keyBase64.isNotEmpty) {
          key = SourceUtils.decodeBase64Loose(keyBase64);
        } else {
          throw const SourceScriptException(
            'imageDecrypt 缺少 keyUtf8/keyBase64',
          );
        }
        final ivLength = (decrypt['ivLength'] as num?)?.toInt() ?? 16;
        final plain = SourceUtils.aesCbcDecrypt(key, bytes, ivLength: ivLength);
        if (!SourceUtils.hasImageMagic(plain)) {
          throw const SourceException('图片解密结果异常');
        }
        return plain;
      } catch (e) {
        lastError = e;
      }
    }
    if (lastError is SourceException) throw lastError;
    throw SourceException('图片下载失败：${lastError ?? '未知错误'}');
  }
}
