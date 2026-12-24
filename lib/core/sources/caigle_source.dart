import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:html/dom.dart';
import 'package:http/http.dart' as http;

import 'comic_source.dart';
import 'source_utils.dart';

/// 拷贝漫画（caigle.org）：HTTP SSR 解析，无加密。
class CaigleSource implements ComicSource {
  static final CaigleSource instance = CaigleSource._();
  CaigleSource._();

  static const String _kBase = 'https://www.caigle.org/';
  static const String _kUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/151.0.0.0 Safari/537.36';
  static const Duration _timeout = Duration(seconds: 15);

  @override
  String get id => 'caigle';

  @override
  String get name => '拷贝漫画';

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

  @override
  Future<List<SourceComicSummary>> search(String keyword) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final url = '${_kBase}search/${Uri.encodeComponent(kw)}.html';
    final doc = SourceUtils.parseHtml(await _getHtml(url));
    final result = <SourceComicSummary>[];
    final seen = <String>{};

    for (final a in doc.querySelectorAll('a.comics-card__poster')) {
      final href = SourceUtils.absoluteUrl(url, a.attributes['href']);
      if (href == null || !seen.add(href)) continue;

      Element? img = a.querySelector('img[src]');
      img ??= a.querySelector('amp-img[src]');
      final cover = SourceUtils.absoluteUrl(url, img?.attributes['src']) ?? '';
      var title = SourceUtils.normalizeSpace(a.attributes['title']);
      if (title.isEmpty) {
        title = SourceUtils.normalizeSpace(img?.attributes['alt']);
      }
      if (title.isEmpty) title = SourceUtils.normalizeSpace(a.text);
      if (title.isEmpty) continue;

      result.add(SourceComicSummary(id: href, title: title, coverUrl: cover));
    }
    return result;
  }

  String _resolveDetailUrl(String comicId) {
    final raw = comicId.trim();
    if (SourceUtils.isHttpUrl(raw)) return raw;
    if (raw.startsWith('/')) {
      return SourceUtils.absoluteUrl(_kBase, raw) ?? '$_kBase$raw';
    }
    if (raw.startsWith('books/')) {
      return SourceUtils.absoluteUrl(_kBase, '/$raw') ?? '$_kBase$raw';
    }
    return '${_kBase}books/$raw.html';
  }

  @override
  Future<SourceComicDetail> getDetail(String comicId) async {
    final url = _resolveDetailUrl(comicId);
    final doc = SourceUtils.parseHtml(await _getHtml(url));

    var title = SourceUtils.normalizeSpace(doc.querySelector('h1')?.text);
    if (title.isEmpty) {
      title = SourceUtils.normalizeSpace(doc.querySelector('title')?.text);
    }

    String coverUrl = '';
    for (final img in doc.querySelectorAll('img[src]')) {
      final src = img.attributes['src'] ?? '';
      if (src.contains('zzxxv')) {
        coverUrl = SourceUtils.absoluteUrl(url, src) ?? '';
        if (coverUrl.isNotEmpty) break;
      }
    }
    if (coverUrl.isEmpty) {
      final og = doc
          .querySelector('meta[property="og:image"]')
          ?.attributes['content'];
      if (og != null && og.trim().isNotEmpty) {
        coverUrl = SourceUtils.absoluteUrl(url, og) ?? '';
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
    for (final token in const ['description', 'desc']) {
      for (final el in SourceUtils.elementsByClassContaining(doc, token)) {
        final t = SourceUtils.normalizeSpace(el.text);
        if (t.isNotEmpty) {
          description = t;
          break;
        }
      }
      if (description.isNotEmpty) break;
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

    // 只解析完整章节目录容器，禁止混入“最新章节”区域
    final chapterLinks = <Element>[];
    for (final container in doc.querySelectorAll('div')) {
      if (SourceUtils.hasClassContaining(container, 'switch-books') &&
          SourceUtils.hasClassContaining(container, 'list')) {
        chapterLinks.addAll(
          container.querySelectorAll('a.comics-chapters__item'),
        );
      }
    }

    final chapters = <SourceChapter>[];
    final seen = <String>{};
    for (final a in chapterLinks) {
      final href = SourceUtils.absoluteUrl(url, a.attributes['href']);
      if (href == null || !seen.add(href)) continue;
      final idx = chapters.length + 1;
      var chTitle = SourceUtils.normalizeSpace(a.attributes['title']);
      if (chTitle.isEmpty) chTitle = SourceUtils.normalizeSpace(a.text);
      if (chTitle.isEmpty) chTitle = '第$idx章';
      chapters.add(
        SourceChapter(
          id: href,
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
      author: author,
      coverUrl: coverUrl,
      description: description,
      tags: tags,
      chapters: chapters,
    );
  }

  String _resolveChapterUrl(String chapterId) {
    final raw = chapterId.trim();
    if (SourceUtils.isHttpUrl(raw)) return raw;
    if (raw.startsWith('/')) {
      return SourceUtils.absoluteUrl(_kBase, raw) ?? '$_kBase$raw';
    }
    return SourceUtils.absoluteUrl(_kBase, raw) ?? raw;
  }

  @override
  Future<List<SourceImage>> getChapterImages(String chapterId) async {
    final url = _resolveChapterUrl(chapterId);
    final doc = SourceUtils.parseHtml(await _getHtml(url));
    final seen = <String>{};
    final result = <SourceImage>[];

    void addImg(Element img, String attr) {
      final abs = SourceUtils.absoluteUrl(url, img.attributes[attr]);
      if (abs != null && seen.add(abs)) {
        result.add(SourceImage(url: abs));
      }
    }

    final primary = doc.querySelectorAll('img.lazy-read');
    if (primary.isNotEmpty) {
      for (final img in primary) {
        addImg(img, 'data-original');
      }
    }
    if (result.isEmpty) {
      for (final img in doc.querySelectorAll('img[data-original]')) {
        addImg(img, 'data-original');
      }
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
