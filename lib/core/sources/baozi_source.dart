import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:html/dom.dart';
import 'package:http/http.dart' as http;

import 'comic_source.dart';
import 'source_utils.dart';

/// 包子漫画（cn.bzmanga.com）：纯 HTTP + HTML，无图片加密。
class BaoziSource implements ComicSource {
  static final BaoziSource instance = BaoziSource._();
  BaoziSource._();

  static const String _kBase = 'https://cn.bzmanga.com/';
  static const String _kUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/151.0.0.0 Safari/537.36';
  static const Duration _timeout = Duration(seconds: 18);
  static final RegExp _genreOnly = RegExp(
    r'^(热血|冒险|搞笑|校园|恋爱|科幻)(\s+(热血|冒险|搞笑|校园|恋爱|科幻))*$',
  );

  @override
  String get id => 'baozi';

  @override
  String get name => '包子漫画';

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
    throw lastError is SourceException
        ? lastError
        : SourceException(lastError?.toString() ?? '请求失败');
  }

  String _cardTitle(Element card) {
    for (final attr in const ['title', 'aria-label']) {
      final t = SourceUtils.normalizeSpace(card.attributes[attr]);
      if (t.isNotEmpty) return t;
    }
    for (final el in card.querySelectorAll('*')) {
      if (el.classes.contains('title')) {
        final t = SourceUtils.normalizeSpace(el.text);
        if (t.isNotEmpty && !_genreOnly.hasMatch(t)) return t;
      }
    }
    for (final el in card.querySelectorAll('img[alt], amp-img[alt]')) {
      final t = SourceUtils.normalizeSpace(el.attributes['alt']);
      if (t.isNotEmpty && !_genreOnly.hasMatch(t)) return t;
    }
    for (final el in card.querySelectorAll('h1, h2, h3')) {
      final t = SourceUtils.normalizeSpace(el.text);
      if (t.isNotEmpty && !_genreOnly.hasMatch(t)) return t;
    }
    return SourceUtils.normalizeSpace(card.text);
  }

  String _cardCover(Element card, String pageUrl) {
    final values = <String>[];
    for (final el in card.querySelectorAll('amp-img, img')) {
      for (final attr in const ['data-src', 'src']) {
        final abs = SourceUtils.absoluteUrl(pageUrl, el.attributes[attr]);
        if (abs != null && !values.contains(abs)) values.add(abs);
      }
    }
    for (final v in values) {
      if (!v.contains('default_cover.png')) return v;
    }
    return values.isEmpty ? '' : values.first;
  }

  List<SourceComicSummary> _parseCards(String html, String pageUrl) {
    final doc = SourceUtils.parseHtml(html);
    final result = <SourceComicSummary>[];
    final seen = <String>{};
    for (final a in doc.querySelectorAll('a[href]')) {
      final href = a.attributes['href']?.trim() ?? '';
      if (!href.startsWith('/comic/')) continue;
      final abs = SourceUtils.absoluteUrl(pageUrl, href);
      if (abs == null || !seen.add(abs)) continue;
      final title = _cardTitle(a);
      if (title.isEmpty || title.toUpperCase() == 'SITEMAP' || title == '导航') {
        continue;
      }
      result.add(
        SourceComicSummary(
          id: abs,
          title: title,
          coverUrl: _cardCover(a, pageUrl),
        ),
      );
    }
    return result;
  }

  @override
  Future<List<SourceComicSummary>> search(String keyword) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final url = '${_kBase}search?q=${Uri.encodeQueryComponent(kw)}';
    return _parseCards(await _getHtml(url), url);
  }

  String _resolveUrl(String raw) {
    final v = raw.trim();
    if (SourceUtils.isHttpUrl(v)) return v;
    if (v.startsWith('/')) {
      return SourceUtils.absoluteUrl(_kBase, v) ?? '$_kBase${v.substring(1)}';
    }
    return SourceUtils.absoluteUrl(_kBase, v) ?? v;
  }

  @override
  Future<SourceComicDetail> getDetail(String comicId) async {
    final url = _resolveUrl(comicId);
    final html = await _getHtml(url);
    final doc = SourceUtils.parseHtml(html);

    var title = SourceUtils.normalizeSpace(doc.querySelector('h1')?.text);
    if (title.isEmpty) {
      for (final el in SourceUtils.elementsByClassContaining(
        doc,
        'comic-title',
      )) {
        final t = SourceUtils.normalizeSpace(el.text);
        if (t.isNotEmpty) {
          title = t;
          break;
        }
      }
    }
    if (title.isEmpty) {
      title = SourceUtils.normalizeSpace(doc.querySelector('title')?.text);
    }

    var cover = '';
    for (final el in doc.querySelectorAll('amp-img, img')) {
      for (final attr in const ['data-src', 'src']) {
        final abs = SourceUtils.absoluteUrl(url, el.attributes[attr]);
        if (abs != null && !abs.contains('default_cover.png')) {
          cover = abs;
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

    // 收集章节：按 (section_slot, chapter_slot) 升序，每个 key 只取首次出现
    final byKey =
        <String, ({int section, int chapter, String url, String title})>{};
    for (final a in doc.querySelectorAll('a.comics-chapters__item')) {
      final href = a.attributes['href'] ?? '';
      final m = RegExp(
        r'section_slot=(\d+).*?chapter_slot=(\d+)',
      ).firstMatch(href);
      if (m == null) continue;
      final section = int.tryParse(m.group(1)!) ?? 0;
      final chapter = int.tryParse(m.group(2)!) ?? 0;
      final abs = SourceUtils.absoluteUrl(url, href);
      if (abs == null) continue;
      final key = '$section:$chapter';
      if (byKey.containsKey(key)) continue;
      var chTitle = SourceUtils.normalizeSpace(a.attributes['title']);
      if (chTitle.isEmpty) chTitle = SourceUtils.normalizeSpace(a.text);
      byKey[key] = (
        section: section,
        chapter: chapter,
        url: abs,
        title: chTitle,
      );
    }
    final entries = byKey.values.toList()
      ..sort((a, b) {
        final c = a.section.compareTo(b.section);
        return c != 0 ? c : a.chapter.compareTo(b.chapter);
      });
    final chapters = <SourceChapter>[];
    for (final e in entries) {
      final idx = chapters.length + 1;
      chapters.add(
        SourceChapter(
          id: e.url,
          title: e.title.isEmpty ? '第$idx章' : e.title,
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

  @override
  Future<List<SourceImage>> getChapterImages(String chapterId) async {
    var currentUrl = _resolveUrl(chapterId);
    var html = await _getHtml(currentUrl);
    final canonical =
        SourceUtils.absoluteUrl(
          currentUrl,
          SourceUtils.parseHtml(html)
                  .querySelector('meta[property="og:url"]')
                  ?.attributes['content'] ??
              SourceUtils.parseHtml(
                html,
              ).querySelector('link[rel="canonical"]')?.attributes['href'],
        ) ??
        currentUrl;
    final pageRoot = canonical.endsWith('.html')
        ? canonical.substring(0, canonical.length - 5)
        : canonical;
    final nextPattern = RegExp(
      '^${RegExp.escape(pageRoot)}(?:_\\d+)?\\.html\$',
    );
    final nextPageRegexes = [
      RegExp(
        r'''<a[^>]*id=["']next-chapter["'][^>]*href=["']([^"']+)''',
        caseSensitive: false,
        dotAll: true,
      ),
      RegExp(
        r'''<div[^>]*class=["'][^"']*next_chapter[^"']*["'][^>]*>\s*<a[^>]*href=["']([^"']+)''',
        caseSensitive: false,
        dotAll: true,
      ),
      RegExp(
        r'''<div[^>]*class=["'][^"']*next_chapter[^"']*["'][^>]*>.*?href=["']([^"']+)''',
        caseSensitive: false,
        dotAll: true,
      ),
    ];
    final visitedPages = <String>{};
    final seenImages = <String>{};
    final result = <SourceImage>[];
    const blocked = [
      'default_cover.png',
      'placeholder',
      '/cover/',
      '/ad/',
      'logo',
    ];

    for (var page = 0; page < 100; page++) {
      if (!visitedPages.add(currentUrl)) break;
      final doc = SourceUtils.parseHtml(html);

      void addFromNode(Element node) {
        final nodes = <Element>[
          if (node.localName == 'img' || node.localName == 'amp-img') node,
          ...node.querySelectorAll('img'),
        ];
        for (final img in nodes) {
          for (final attr in const ['data-src', 'src']) {
            final rawAttr = img.attributes[attr];
            if (rawAttr == null || rawAttr.trim().startsWith('data:')) continue;
            final abs = SourceUtils.absoluteUrl(currentUrl, rawAttr);
            if (abs == null) continue;
            final lower = abs.toLowerCase();
            if (blocked.any(lower.contains)) continue;
            if (seenImages.add(abs)) result.add(SourceImage(url: abs));
          }
        }
      }

      var primary = doc.querySelectorAll('[id^="chapter-img-"]');
      if (primary.isEmpty) primary = doc.querySelectorAll('amp-img, img');
      for (final node in primary) {
        addFromNode(node);
      }

      String? nextUrl;
      for (final re in nextPageRegexes) {
        final m = re.firstMatch(html);
        if (m != null) {
          final candidate = SourceUtils.absoluteUrl(currentUrl, m.group(1));
          if (candidate != null && nextPattern.hasMatch(candidate)) {
            nextUrl = candidate;
            break;
          }
        }
      }
      if (nextUrl == null || visitedPages.contains(nextUrl)) break;
      currentUrl = nextUrl;
      html = await _getHtml(currentUrl);
    }
    return result;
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
