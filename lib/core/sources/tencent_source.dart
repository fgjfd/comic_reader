import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:html/dom.dart';
import 'package:http/http.dart' as http;

import 'comic_source.dart';
import 'source_utils.dart';
import 'tencent_js_eval.dart';

/// 腾讯动漫（ac.qq.com）：HTTP + HTML，章节图片 DATA 需要 nonce JS 表达式与字符移位解码。
///
/// 公开免费章节可直接阅读；付费/VIP 章节会在章节页检测并给出提示，不做绕过。
class TencentSource implements ComicSource {
  static final TencentSource instance = TencentSource._();
  TencentSource._();

  static const String _kBase = 'https://ac.qq.com/';
  static const String _kUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
  static const Duration _timeout = Duration(seconds: 20);

  @override
  String get id => 'tencent';

  @override
  String get name => '腾讯动漫';

  @override
  String get baseUrl => _kBase;

  @override
  String get imageReferer => _kBase;

  @override
  Map<String, String> get imageHeaders => {
    'User-Agent': _kUa,
    'Referer': _kBase,
    'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
  };

  Map<String, String> _htmlHeaders() => {
    'User-Agent': _kUa,
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Language': 'zh-CN,zh;q=0.9',
    'Referer': _kBase,
  };

  Future<String> _getHtml(String url) async {
    Object? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final resp = await http
            .get(Uri.parse(url), headers: _htmlHeaders())
            .timeout(_timeout);
        if (resp.statusCode == 200) {
          return utf8.decode(resp.bodyBytes, allowMalformed: true);
        }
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
      if (attempt < 2) {
        await Future<void>.delayed(Duration(milliseconds: 500 * (attempt + 1)));
      }
    }
    final err = lastError;
    if (err is SourceException) throw err;
    throw SourceException(err?.toString() ?? '请求失败');
  }

  static bool _validImageUrl(String? url) {
    if (url == null || !SourceUtils.isHttpUrl(url)) return false;
    final lower = url.toLowerCase();
    return !const ['blank.gif', 'logo', 'ad.', 'advert'].any(lower.contains);
  }

  static bool _rejectTitle(String title) {
    if (title.isEmpty) return true;
    const junk = ['开始阅读', '继续阅读', '详情', '收起', '展开'];
    if (junk.contains(title)) return true;
    if (RegExp(r'^(?:更新至|连载至|全|更新)?\s*\d+\s*(?:话|章|回|集)$').hasMatch(title)) {
      return true;
    }
    if (title.length > 120 || title.contains('Created with Sketch')) {
      return true;
    }
    return false;
  }

  List<SourceComicSummary> _parseCards(String html, String pageUrl) {
    final doc = SourceUtils.parseHtml(html);
    final result = <SourceComicSummary>[];
    final seen = <String>{};

    for (final a in doc.querySelectorAll('a[href]')) {
      final href = a.attributes['href'] ?? '';
      final idMatch = RegExp(
        r'/comic/comicinfo/id/(\d+)',
        caseSensitive: false,
      ).firstMatch(href);
      if (idMatch == null) continue;
      final url = '${_kBase}Comic/ComicInfo/id/${idMatch.group(1)}';
      if (!seen.add(url)) continue;

      final root = (a.parent?.localName == 'li') ? a.parent! : a;
      var title = '';
      for (final attr in const ['title', 'aria-label']) {
        final t = SourceUtils.normalizeSpace(a.attributes[attr]);
        if (!_rejectTitle(t)) {
          title = t;
          break;
        }
      }
      if (title.isEmpty) {
        for (final el in root.querySelectorAll('[class]')) {
          if (el.classes.contains('book_name') ||
              el.classes.contains('book-name') ||
              el.classes.contains('comic_name')) {
            final link = el.querySelector('a[title]');
            var t = SourceUtils.normalizeSpace(link?.attributes['title']);
            if (t.isEmpty) {
              t = SourceUtils.normalizeSpace(link?.text ?? el.text);
            }
            if (!_rejectTitle(t)) {
              title = t;
              break;
            }
          }
        }
      }
      if (title.isEmpty) {
        for (final img in a.querySelectorAll('img[alt]')) {
          final t = SourceUtils.normalizeSpace(img.attributes['alt']);
          if (!_rejectTitle(t)) {
            title = t;
            break;
          }
        }
      }
      if (title.isEmpty) {
        for (final el in a.querySelectorAll('h1, h2, h3, h4')) {
          if (SourceUtils.hasClassContaining(el, 'update')) continue;
          final t = SourceUtils.normalizeSpace(el.text);
          if (!_rejectTitle(t)) {
            title = t;
            break;
          }
        }
      }
      if (title.isEmpty) {
        final t = SourceUtils.normalizeSpace(a.text);
        if (!_rejectTitle(t)) title = t;
      }
      if (title.isEmpty) continue;

      var cover = '';
      for (final img in a.querySelectorAll('img')) {
        for (final attr in const [
          'data-src',
          'data-original',
          'src',
          'data-lazy-src',
        ]) {
          final abs = SourceUtils.absoluteUrl(pageUrl, img.attributes[attr]);
          if (_validImageUrl(abs)) {
            cover = abs!;
            break;
          }
        }
        if (cover.isNotEmpty) break;
      }

      result.add(
        SourceComicSummary(
          id: url,
          title: title,
          coverUrl: sourceCoverFallback(cover),
        ),
      );
    }
    return result;
  }

  String sourceCoverFallback(String cover) {
    if (cover.isEmpty) return '';
    // //gtimg... 协议相对地址在 absoluteUrl 时已补全 https
    return cover;
  }

  @override
  Future<List<SourceComicSummary>> search(String keyword) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final url =
        '${_kBase}Comic/searchList?search=${Uri.encodeQueryComponent(kw)}';
    return _parseCards(await _getHtml(url), url);
  }

  String _normalizeDetailUrl(String comicId) {
    final raw = comicId.trim();
    final digits = RegExp(r'^\d+$');
    if (digits.hasMatch(raw)) {
      return '${_kBase}Comic/ComicInfo/id/$raw';
    }
    if (SourceUtils.isHttpUrl(raw)) {
      final m = RegExp(
        r'/Comic/ComicInfo/id/(\d+)',
        caseSensitive: false,
      ).firstMatch(raw);
      if (m != null) return '${_kBase}Comic/ComicInfo/id/${m.group(1)}';
      return raw;
    }
    final m = RegExp(
      r'/Comic/ComicInfo/id/(\d+)',
      caseSensitive: false,
    ).firstMatch(raw);
    if (m != null) return '${_kBase}Comic/ComicInfo/id/${m.group(1)}';
    return SourceUtils.absoluteUrl(_kBase, raw) ?? '$_kBase$raw';
  }

  @override
  Future<SourceComicDetail> getDetail(String comicId) async {
    final url = _normalizeDetailUrl(comicId);
    final html = await _getHtml(url);
    final doc = SourceUtils.parseHtml(html);

    var title = SourceUtils.normalizeSpace(doc.querySelector('h1')?.text);
    if (title.isEmpty) {
      title = SourceUtils.normalizeSpace(doc.querySelector('h2')?.text);
    }
    if (title.isEmpty) {
      title = SourceUtils.normalizeSpace(doc.querySelector('title')?.text);
    }

    var cover = '';
    for (final img in doc.querySelectorAll('img')) {
      for (final attr in const [
        'data-src',
        'data-original',
        'src',
        'data-lazy-src',
      ]) {
        final abs = SourceUtils.absoluteUrl(url, img.attributes[attr]);
        if (_validImageUrl(abs)) {
          cover = abs!;
          break;
        }
      }
      if (cover.isNotEmpty) break;
    }

    final authorParts = <String>[];
    for (final el in SourceUtils.elementsByClassContaining(doc, 'author')) {
      final t = SourceUtils.normalizeSpace(el.text);
      if (t.isNotEmpty) authorParts.add(t);
    }

    var description = '';
    for (final el in SourceUtils.elementsByClassContaining(doc, 'intro')) {
      final t = SourceUtils.normalizeSpace(el.text);
      if (t.isNotEmpty) {
        description = t;
        break;
      }
    }
    if (description.isEmpty) {
      description = SourceUtils.normalizeSpace(
        doc.querySelector('meta[name="description"]')?.attributes['content'],
      );
    }

    final tags = <String>[];
    for (final el in SourceUtils.elementsByClassContaining(doc, 'tag')) {
      final t = SourceUtils.normalizeSpace(el.text);
      if (t.isNotEmpty && !tags.contains(t)) tags.add(t);
    }

    // 章节：优先 ol li a[href*=ComicView]，再回退章节容器
    final anchors = <Element>[];
    final seenAnchors = <Element>{};
    void addAnchors(Iterable<Element> list) {
      for (final a in list) {
        if (seenAnchors.add(a)) anchors.add(a);
      }
    }

    addAnchors(
      doc
          .querySelectorAll('ol li a[href]')
          .where((a) => (a.attributes['href'] ?? '').contains('/ComicView/')),
    );
    if (anchors.isEmpty) {
      for (final el in doc.querySelectorAll('div[class]')) {
        if (SourceUtils.hasClassContaining(el, 'chapter') ||
            SourceUtils.hasClassContaining(el, 'comic-chapter')) {
          addAnchors(el.querySelectorAll('a[href]'));
        }
      }
    }
    if (anchors.isEmpty) {
      addAnchors(
        doc
            .querySelectorAll('span a[href]')
            .where((a) => (a.attributes['href'] ?? '').contains('/ComicView/')),
      );
    }

    final chapters = <SourceChapter>[];
    final seenUrls = <String>{};
    const skipTexts = {'开始阅读', '继续阅读', '从头开始阅读'};
    for (final a in anchors) {
      final abs = SourceUtils.absoluteUrl(url, a.attributes['href']);
      if (abs == null || !abs.contains('/ComicView/') || !seenUrls.add(abs)) {
        continue;
      }
      var chTitle = SourceUtils.normalizeSpace(a.text);
      chTitle = chTitle.replaceFirst(RegExp(r'\s*更新时间[:：].*$'), '').trim();
      if (skipTexts.contains(chTitle)) continue;
      if (chTitle.isEmpty) {
        chTitle = SourceUtils.normalizeSpace(a.attributes['title']);
      }
      if (chTitle.isEmpty) {
        chTitle = SourceUtils.normalizeSpace(a.attributes['aria-label']);
      }
      final idx = chapters.length + 1;
      if (chTitle.isEmpty) chTitle = '第$idx话';
      chapters.add(
        SourceChapter(
          id: abs,
          title: chTitle,
          index: idx,
          locked: false,
          imageCount: 0,
        ),
      );
    }

    return SourceComicDetail(
      id: url,
      title: title.isEmpty ? '漫画' : title,
      author: authorParts.join(' '),
      coverUrl: cover,
      description: description,
      tags: tags,
      chapters: chapters,
    );
  }

  /// 用 nonce 对 DATA 做字符移位删除后 Base64/JSON 解码，返回图片 URL 列表。
  static List<String> decodeTencentData(String data, String nonce) {
    final chars = data.split('');
    final segments = RegExp(
      r'\d+[a-zA-Z]+',
    ).allMatches(nonce).map((m) => m.group(0)!).toList().reversed;
    for (final seg in segments) {
      final dm = RegExp(r'^(\d+)').firstMatch(seg);
      if (dm == null) continue;
      final locate = (int.tryParse(dm.group(1)!) ?? 0) & 255;
      final letters = seg.replaceAll(RegExp(r'\d+'), '');
      final strLen = letters.length;
      if (locate < chars.length && strLen > 0) {
        final end = math.min(locate + strLen, chars.length);
        chars.removeRange(locate, end);
      }
    }
    final joined = chars.join();
    final clean = joined.replaceAll(RegExp(r'[^A-Za-z0-9+/=]'), '');
    final padded = clean + '=' * ((4 - clean.length % 4) % 4);
    Uint8List bytes;
    try {
      bytes = Base64Decoder().convert(padded);
    } catch (_) {
      throw const SourceException('章节数据解码失败');
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    dynamic json;
    try {
      json = jsonDecode(text);
    } catch (_) {
      throw const SourceException('章节数据解析失败');
    }
    if (json is! Map) throw const SourceException('章节数据格式异常');
    final picture = json['picture'];
    final urls = <String>[];
    if (picture is List) {
      for (final item in picture) {
        String? raw;
        if (item is Map) raw = item['url']?.toString();
        if (item is String) raw = item;
        final abs = SourceUtils.absoluteUrl(_kBase, raw);
        if (abs != null && SourceUtils.isHttpUrl(abs) && !urls.contains(abs)) {
          urls.add(abs);
        }
      }
    }
    return urls;
  }

  String? _extractNonce(String html) {
    final exprs = RegExp(
      r'window\["[^"]*"\s*\+\s*"[^"]*"\]\s*=\s*(.+?);',
      dotAll: true,
    ).allMatches(html).map((m) => m.group(1)!.trim()).toList();
    for (final expr in exprs.reversed) {
      try {
        final value = evalTencentNonceExpr(expr);
        if (value.isNotEmpty) return value;
      } catch (_) {
        // 尝试下一个表达式
      }
    }
    // 兜底：部分页面使用单独的常量拼接
    for (final m in RegExp(
      r'''window\[["']no["']\s*\+\s*["']nce["']\]\s*=\s*(.+?);''',
      dotAll: true,
    ).allMatches(html)) {
      try {
        final value = evalTencentNonceExpr(m.group(1)!.trim());
        if (value.isNotEmpty) return value;
      } catch (_) {}
    }
    return null;
  }

  @override
  Future<List<SourceImage>> getChapterImages(String chapterId) async {
    final url =
        SourceUtils.absoluteUrl(_kBase, chapterId.trim()) ?? chapterId.trim();
    final html = await _getHtml(url);

    final hasData = html.contains('var DATA =');
    if (!hasData &&
        const ['请登录', '登录后', 'VIP专享', '付费章节', '购买章节'].any(html.contains)) {
      throw const SourceException('该章节需要登录或付费，暂不支持下载');
    }
    final dataMatch = RegExp(r"var\s+DATA\s*=\s*'([^']+)'").firstMatch(html);
    if (dataMatch == null) {
      throw const SourceException('未找到章节图片数据（可能需要登录或已改版）');
    }
    final nonce = _extractNonce(html);
    if (nonce == null || nonce.isEmpty) {
      throw const SourceException('未能解析章节 nonce，无法解密图片');
    }
    final urls = decodeTencentData(dataMatch.group(1)!, nonce);
    if (urls.isEmpty) {
      throw const SourceException('该章节没有可显示的图片');
    }
    return urls.map((u) => SourceImage(url: u)).toList();
  }

  @override
  Future<Uint8List> fetchImageBytes(String url) async {
    final abs = SourceUtils.absoluteUrl(_kBase, url);
    if (abs == null) throw const SourceException('图片地址无效');
    try {
      final resp = await http
          .get(Uri.parse(abs), headers: imageHeaders)
          .timeout(_timeout);
      if (resp.statusCode != 200) {
        throw SourceException('图片下载失败（HTTP ${resp.statusCode}）');
      }
      if (resp.bodyBytes.isEmpty) {
        throw const SourceException('图片内容为空');
      }
      return resp.bodyBytes;
    } on TimeoutException {
      throw const SourceException('图片下载超时，请稍后重试');
    } on SocketException {
      throw const SourceException('网络不可用，请检查网络连接');
    } on SourceException {
      rethrow;
    } catch (e) {
      throw SourceException('图片下载失败：$e');
    }
  }
}
