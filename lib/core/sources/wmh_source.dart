import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:html/dom.dart';
import 'package:http/http.dart' as http;

import 'comic_source.dart';
import 'source_utils.dart';

/// 漫画1234（m.wmh1234.com）：纯 HTTP + HTML，无图片加密。
///
/// 移动站必须使用 http；章节页可能通过 location.replace 跳转阅读器。
class WmhSource implements ComicSource {
  static final WmhSource instance = WmhSource._();
  WmhSource._();

  static const String _kBase = 'http://m.wmh1234.com/';
  static const String _kWww = 'https://www.wmh1234.com';
  static const String _kUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/151.0.0.0 Safari/537.36';
  static const Duration _timeout = Duration(seconds: 30);

  static const List<String> _blockedImageTokens = [
    'placeholder',
    'blank.gif',
    'spacer',
    'logo',
    'avatar',
    'ad.',
    'data:image',
    '/ad/',
    'monotag',
    'g-mh-lite',
    'g-mh-900',
    '18mh-900',
  ];

  @override
  String get id => 'wmh';

  @override
  String get name => '漫画1234';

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

  String _rewriteMobile(String url) {
    return url
        .replaceFirst('https://m.wmh1234.com', 'http://m.wmh1234.com')
        .replaceFirst('https://www.wmh1234.com', 'http://m.wmh1234.com');
  }

  Future<String> _fetchHtml(
    String url, {
    int attempts = 2,
    bool allowWwwFallback = false,
  }) async {
    final target = _rewriteMobile(url);
    Object? lastError;

    Future<String?> tryFetch(String u) async {
      try {
        final resp = await http
            .get(Uri.parse(u), headers: _htmlHeaders())
            .timeout(_timeout);
        if (resp.statusCode == 200) {
          return utf8.decode(resp.bodyBytes, allowMalformed: true);
        }
        lastError = SourceException('请求失败（HTTP ${resp.statusCode}）');
      } on TimeoutException {
        lastError = const SourceException('网络请求超时，请稍后重试');
      } on SocketException {
        lastError = const SourceException('网络不可用，请检查网络连接');
      } on http.ClientException {
        lastError = const SourceException('网络请求失败，请稍后重试');
      } catch (e) {
        lastError = SourceException('请求失败：$e');
      }
      return null;
    }

    for (var i = 0; i < attempts; i++) {
      final html = await tryFetch(target);
      if (html != null) return html;
      if (i < attempts - 1) {
        await Future<void>.delayed(Duration(milliseconds: 400 * (i + 1)));
      }
    }
    if (allowWwwFallback && target.startsWith('http://m.wmh1234.com')) {
      final fallback = target.replaceFirst('http://m.wmh1234.com', _kWww);
      final html = await tryFetch(fallback);
      if (html != null) return html;
    }
    final err = lastError;
    if (err is SourceException) throw err;
    throw SourceException(err?.toString() ?? '请求失败');
  }

  bool _validImage(String? url) {
    if (url == null || !SourceUtils.isHttpUrl(url)) return false;
    final lower = url.toLowerCase();
    return !_blockedImageTokens.any(lower.contains);
  }

  String? _firstImgAttr(Element img, List<String> attrs) {
    return SourceUtils.firstAttr(img, attrs);
  }

  List<SourceComicSummary> _parseCards(String html, String pageUrl) {
    final doc = SourceUtils.parseHtml(html);
    final result = <SourceComicSummary>[];
    final seen = <String>{};

    for (final a in doc.querySelectorAll('a[href]')) {
      final abs = SourceUtils.absoluteUrl(pageUrl, a.attributes['href']);
      if (abs == null) continue;
      final path = Uri.tryParse(abs)?.path ?? '';
      final newStyle = RegExp(r'/comic/\d+\.html$').hasMatch(path);
      final legacy =
          path.contains('/manhua/') &&
          !path.contains('/manhua/theme') &&
          !path.contains('/manhua/area') &&
          !path.contains('/manhua/tag') &&
          !path.contains('/manhua/category');
      if (!newStyle && !legacy) continue;
      if (!seen.add(abs)) continue;

      var title = '';
      for (final img in a.querySelectorAll('img[alt]')) {
        final alt = SourceUtils.normalizeSpace(img.attributes['alt']);
        if (alt.isNotEmpty && alt.toLowerCase() != 'logo' && alt != '广告') {
          title = alt;
          break;
        }
      }
      if (title.isEmpty) {
        title = SourceUtils.normalizeSpace(a.attributes['title']);
      }
      if (title.isEmpty) title = SourceUtils.normalizeSpace(a.text);
      if (newStyle) {
        title = title.replaceFirst(RegExp(r'^(?:▶\s*)+'), '');
        title = title.split(RegExp(r'\s+(?:连载中|已完结|完结|第\d+话)')).first.trim();
      }
      if (title.isEmpty ||
          const ['广告', '广告位', '开始阅读', '继续阅读'].contains(title)) {
        continue;
      }

      var cover = '';
      for (final img in a.querySelectorAll('img')) {
        final raw = _firstImgAttr(img, const [
          'data-src',
          'data-original',
          'data-lazy-src',
          'src',
        ]);
        final coverAbs = SourceUtils.absoluteUrl(pageUrl, raw);
        if (_validImage(coverAbs)) {
          cover = coverAbs!;
          break;
        }
      }

      result.add(SourceComicSummary(id: abs, title: title, coverUrl: cover));
    }
    return result;
  }

  @override
  Future<List<SourceComicSummary>> search(String keyword) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final url = '${_kBase}search?key=${Uri.encodeQueryComponent(kw)}';
    return _parseCards(await _fetchHtml(url, attempts: 2), url);
  }

  String _resolveRef(String ref) {
    final raw = ref.trim();
    if (SourceUtils.isHttpUrl(raw)) return _rewriteMobile(raw);
    if (raw.startsWith('comic/') || raw.startsWith('manhua/')) {
      return _rewriteMobile('$_kBase$raw');
    }
    return _rewriteMobile('${_kBase}manhua/$raw');
  }

  @override
  Future<SourceComicDetail> getDetail(String comicId) async {
    final url = _resolveRef(comicId);
    final html = await _fetchHtml(url, allowWwwFallback: true);
    final doc = SourceUtils.parseHtml(html);

    var title = '';
    final h = doc.querySelector('h1') ?? doc.querySelector('h2');
    title = SourceUtils.normalizeSpace(h?.text);
    if (title.isEmpty || title == '作品详情' || title == '漫画详情') {
      final pageTitle = SourceUtils.normalizeSpace(
        doc.querySelector('title')?.text,
      );
      title = pageTitle
          .replaceFirst(RegExp(r'\s*[-_|]\s*漫画1234[^-_|]*$'), '')
          .trim();
    }

    String cover = '';
    final candidates = <Element>[];
    final seenEls = <Element>{};
    void addAll(Iterable<Element> els) {
      for (final e in els) {
        if (seenEls.add(e)) candidates.add(e);
      }
    }

    addAll(doc.querySelectorAll('main img'));
    addAll(
      doc
          .querySelectorAll('img[class]')
          .where((e) => SourceUtils.hasClassContaining(e, 'cover')),
    );
    addAll(doc.querySelectorAll('img'));
    for (final img in candidates) {
      final raw = _firstImgAttr(img, const [
        'src',
        'data-src',
        'data-original',
        'data-lazy-src',
      ]);
      final abs = SourceUtils.absoluteUrl(url, raw);
      if (_validImage(abs)) {
        cover = abs!;
        break;
      }
    }

    var author = '';
    for (final el in SourceUtils.elementsByClassContaining(doc, 'author')) {
      final t = SourceUtils.normalizeSpace(el.text);
      if (t.isNotEmpty) {
        author = t;
        break;
      }
    }

    var description = '';
    for (final token in const ['description', 'intro']) {
      for (final el in SourceUtils.elementsByClassContaining(doc, token)) {
        final t = SourceUtils.normalizeSpace(el.text);
        if (t.isNotEmpty) {
          description = t;
          break;
        }
      }
      if (description.isNotEmpty) break;
    }

    final newStyle = RegExp(
      r'/comic/\d+\.html$',
    ).hasMatch(Uri.tryParse(url)?.path ?? '');
    final chapters = <SourceChapter>[];
    final seen = <String>{};
    final skipTexts = {'开始阅读', '继续阅读', '从头开始阅读'};
    for (final a in doc.querySelectorAll('a[href]')) {
      final abs = SourceUtils.absoluteUrl(url, a.attributes['href']);
      if (abs == null) continue;
      final path = Uri.tryParse(abs)?.path ?? '';
      final accept =
          path.contains('/go/') ||
          (newStyle && RegExp(r'^/comic/\d+/\d+\.html$').hasMatch(path));
      if (!accept || !seen.add(abs)) continue;

      final text = SourceUtils.normalizeSpace(a.text);
      if (skipTexts.contains(text)) continue;
      var chTitle = SourceUtils.normalizeSpace(a.attributes['title']);
      if (chTitle.isEmpty) {
        chTitle = SourceUtils.normalizeSpace(a.attributes['aria-label']);
      }
      if (chTitle.isEmpty) chTitle = text;
      final idx = chapters.length + 1;
      if (chTitle.isEmpty) chTitle = '第$idx章';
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
    if (newStyle) {
      final reversed = chapters.reversed.toList();
      chapters
        ..clear()
        ..addAll(reversed);
      for (var i = 0; i < chapters.length; i++) {
        chapters[i] = SourceChapter(
          id: chapters[i].id,
          title: chapters[i].title,
          index: i + 1,
          locked: false,
          imageCount: 0,
        );
      }
    }

    return SourceComicDetail(
      id: url,
      title: title.isEmpty ? '漫画' : title,
      author: author,
      coverUrl: cover,
      description: description,
      tags: const [],
      chapters: chapters,
    );
  }

  @override
  Future<List<SourceImage>> getChapterImages(String chapterId) async {
    var currentUrl = _rewriteMobile(chapterId.trim());
    var html = await _fetchHtml(currentUrl, attempts: 3);

    for (var hop = 0; hop < 3; hop++) {
      final m = RegExp(
        r'''location\.replace\(\s*["']([^"']+)["']''',
      ).firstMatch(html);
      if (m == null) break;
      final next = SourceUtils.absoluteUrl(currentUrl, m.group(1));
      if (next == null || _rewriteMobile(next) == currentUrl) break;
      currentUrl = _rewriteMobile(next);
      html = await _fetchHtml(currentUrl, attempts: 3);
    }

    final doc = SourceUtils.parseHtml(html);
    final seen = <String>{};
    final result = <SourceImage>[];
    for (final img in doc.querySelectorAll('img')) {
      final raw = _firstImgAttr(img, const [
        'data-src',
        'data-original',
        'data-lazy-src',
        'src',
      ]);
      final abs = SourceUtils.absoluteUrl(currentUrl, raw);
      if (abs == null) continue;
      final lower = abs.toLowerCase();
      if (lower.contains('/images/cover/') ||
          lower.contains('placeholder') ||
          lower.contains('/template/') ||
          !_validImage(abs)) {
        continue;
      }
      if (seen.add(abs)) result.add(SourceImage(url: abs));
    }
    return result;
  }

  @override
  Future<Uint8List> fetchImageBytes(String url) async {
    final abs = SourceUtils.absoluteUrl(_kBase, _rewriteMobile(url));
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
