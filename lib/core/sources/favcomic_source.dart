import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:html/dom.dart';
import 'package:http/http.dart' as http;

import 'comic_source.dart';
import 'source_utils.dart';

/// 喜漫漫画（咕咚漫画 kutoon.com）在线漫画源。
///
/// 免费章节可直接搜索、查看并下载；会员专享章节需要登录并填写 Cookie，
/// 未填写 Cookie 时会员章节会标记为锁定并跳过。
/// 图片使用 AES-CBC（前 16 字节为 IV）；章节图片的作品密钥由页面
/// `[data-k]` 属性经固定 wrapKey 解包得到，再用于解密图片。
class FavcomicSource implements ComicSource {
  static const String _kBaseUrl = 'https://www.kutoon.com/';
  static const String _kUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
  static const String _kAcceptHtml =
      'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8';
  static const String _kAcceptImage =
      'image/avif,image/webp,image/apng,image/*,*/*;q=0.8';
  static const String _kAcceptLanguage = 'zh-CN,zh;q=0.9';

  static const String _kBaseKeyB64 = 'NlgrYjYuRT5ic1hifSs9Tg==';
  static const String _kWrapKeyB64 = 'TEFXZDZLUGdDek90anhHTg==';

  static final Uint8List _kBaseKey = SourceUtils.decodeBase64Loose(
    _kBaseKeyB64,
  );
  static final Uint8List _kWrapKey = SourceUtils.decodeBase64Loose(
    _kWrapKeyB64,
  );

  static const Duration _kTimeout = Duration(seconds: 25);
  static const int _kMaxSearchItems = 120;

  static const bool requiresLogin = true;

  static final FavcomicSource instance = FavcomicSource._();

  FavcomicSource._();

  /// 可选的用户 Cookie（UI 尚未接入 Cookie 输入；为空时仅访问公开内容）。
  String cookie = '';

  final Map<String, Uint8List> _keyCache = <String, Uint8List>{};
  final Map<String, Uint8List> _keyByUrl = <String, Uint8List>{};

  @override
  String get id => 'favcomic';

  @override
  String get name => '喜漫漫画';

  @override
  String get baseUrl => _kBaseUrl;

  @override
  String get imageReferer => _kBaseUrl;

  Map<String, String> get _pageHeaders {
    final headers = <String, String>{
      'User-Agent': _kUserAgent,
      'Accept': _kAcceptHtml,
      'Accept-Language': _kAcceptLanguage,
      'Referer': _kBaseUrl,
    };
    final c = cookie.trim();
    if (c.isNotEmpty) headers['Cookie'] = c;
    return headers;
  }

  @override
  Map<String, String> get imageHeaders {
    final headers = <String, String>{
      'User-Agent': _kUserAgent,
      'Referer': imageReferer,
      'Accept': _kAcceptImage,
    };
    final c = cookie.trim();
    if (c.isNotEmpty) headers['Cookie'] = c;
    return headers;
  }

  // ---------------------------------------------------------------------------
  // ComicSource 接口
  // ---------------------------------------------------------------------------

  @override
  Future<List<SourceComicSummary>> search(String keyword) async {
    final url =
        '${_kBaseUrl}search?keyword=${Uri.encodeQueryComponent(keyword)}';
    final html = await _fetchHtml(url);
    return parseSearchHtml(html, url);
  }

  @override
  Future<SourceComicDetail> getDetail(String comicId) async {
    final detailUrl = _resolveTargetUrl(comicId);
    final html = await _fetchHtml(detailUrl);
    final detail = parseDetailHtml(html, detailUrl, cookie: cookie);
    if (detail.coverUrl.isNotEmpty) {
      _keyByUrl[detail.coverUrl] = _kBaseKey;
    }
    return detail;
  }

  @override
  Future<List<SourceImage>> getChapterImages(String chapterId) async {
    final chapterUrl = _resolveTargetUrl(chapterId);
    final html = await _fetchHtml(chapterUrl);
    final doc = SourceUtils.parseHtml(html);
    if (_hasPaywall(doc, html)) {
      throw const SourceException('该章节需要登录或会员 Cookie，暂不支持下载');
    }
    final key = _chapterKey(doc);
    final urls = _extractChapterImageUrls(doc, chapterUrl);
    if (urls.isEmpty) {
      throw const SourceException('喜漫漫画章节没有可用图片');
    }
    for (final url in urls) {
      _keyByUrl[url] = key;
    }
    return [for (final url in urls) SourceImage(url: url)];
  }

  @override
  Future<Uint8List> fetchImageBytes(String url) async {
    final raw = url.trim();
    if (raw.isEmpty) {
      throw const SourceException('图片地址为空');
    }
    final resolved = SourceUtils.absoluteUrl(_kBaseUrl, raw) ?? raw;
    final uri = Uri.tryParse(resolved);
    if (uri == null) {
      throw SourceException('无效的图片地址：$url');
    }
    final key = _keyByUrl[raw] ?? _keyByUrl[resolved] ?? _kBaseKey;
    final resp = await _get(uri, headers: imageHeaders);
    if (resp.statusCode != 200) {
      throw SourceException('图片下载失败（HTTP ${resp.statusCode}）');
    }
    if (resp.bodyBytes.isEmpty) {
      throw const SourceException('图片下载失败：服务器返回空内容');
    }
    return decryptImageBytes(key, resp.bodyBytes);
  }

  // ---------------------------------------------------------------------------
  // 网络
  // ---------------------------------------------------------------------------

  Future<String> _fetchHtml(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) {
      throw SourceException('无效的请求地址：$url');
    }
    final resp = await _get(uri, headers: _pageHeaders);
    if (resp.statusCode != 200) {
      throw SourceException('喜漫漫画请求失败（HTTP ${resp.statusCode}）');
    }
    return utf8.decode(resp.bodyBytes, allowMalformed: true);
  }

  Future<http.Response> _get(
    Uri uri, {
    required Map<String, String> headers,
  }) async {
    try {
      return await http.get(uri, headers: headers).timeout(_kTimeout);
    } on TimeoutException {
      throw const SourceException('喜漫漫画请求超时，请检查网络后重试');
    } on SocketException catch (e) {
      throw SourceException('喜漫漫画网络连接失败：${e.message}');
    } on http.ClientException catch (e) {
      throw SourceException('喜漫漫画请求失败：${e.message}');
    } on Exception catch (e) {
      throw SourceException('喜漫漫画请求失败：$e');
    }
  }

  /// 解析详情/章节地址：支持绝对 URL、`/comic/...` 相对路径，以及编码 ref。
  static String _resolveTargetUrl(String value) {
    final raw = value.trim();
    if (raw.isEmpty) {
      throw const SourceException('漫画 ID 不能为空');
    }
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      return raw;
    }
    if (raw.startsWith('/comic/')) {
      return SourceUtils.absoluteUrl(_kBaseUrl, raw) ?? raw;
    }
    final decoded = _tryDecodeRef(raw);
    final resolved = SourceUtils.absoluteUrl(_kBaseUrl, decoded ?? raw);
    if (resolved == null) {
      throw SourceException('无效的漫画地址：$raw');
    }
    return resolved;
  }

  static String? _tryDecodeRef(String value) {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,160}$').hasMatch(value)) return null;
    try {
      final decoded = utf8.decode(
        SourceUtils.decodeBase64Loose(value, urlsafe: true),
      );
      if (decoded.startsWith('http://') ||
          decoded.startsWith('https://') ||
          decoded.startsWith('/')) {
        return decoded;
      }
    } catch (_) {
      // 不是合法 ref，按普通路径处理。
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // 搜索卡片解析（移植 category_parser.parse_category_cards）
  // ---------------------------------------------------------------------------

  static const Set<String> _navTexts = {
    '首页',
    '首頁',
    '分类',
    '分類',
    '全部',
    '排行',
    '更多',
    '更多分类',
    '更多分類',
    '开始阅读',
    '開始閱讀',
    '继续阅读',
    '繼續閱讀',
    '从头开始阅读',
    '從頭開始閱讀',
    '我的书架',
    '我的書架',
    '登录',
    '登陆',
    '註冊',
    '注册',
    '搜索',
    '最新更新',
    '最近更新',
    '人气推荐',
    '熱門',
    '热门',
    '返回',
    '上一页',
    '上一頁',
    '下一页',
    '下一頁',
    '尾页',
    '尾頁',
    '末页',
    '末頁',
  };

  static final RegExp _comicLinkRe = RegExp(
    r'/comic/[^/?#]+/?$',
    caseSensitive: false,
  );
  static final RegExp _altSuffixRe = RegExp(r'\s*(?:漫画封面|漫畫封面|漫画图片|封面图|封面)$');
  static final RegExp _genericChapterRe = RegExp(
    r'^(?:第\s*)?\d+(?:\.\d+)?\s*[话話章回节節集卷部]?$',
  );
  static final RegExp _numericOnlyRe = RegExp(r'^[\d\s./-]+$');
  static final RegExp _badCoverRe = RegExp(
    r'(default_cover|blank\.gif|placeholder|loading|spacer|pixel|data:image)',
    caseSensitive: false,
  );
  static final RegExp _logoBasenameRe = RegExp(
    r'^(?:s?logo|site[-_]?logo|default_cover|blank|placeholder|loading|spacer|pixel)(?:[._-]|$)',
    caseSensitive: false,
  );
  static final RegExp _styleUrlRe = RegExp(
    r"""url\(['"]?([^)'"]+)""",
    caseSensitive: false,
  );

  static const List<String> _excludedLinkTokens = [
    '/search?',
    '/classify?page=',
    '/category/tags/0',
    '/manga-genre/',
    '/manga-tag/',
    '/cate?',
    '/tag/0',
    'javascript:',
    'mailto:',
  ];

  static const List<String> _coverAttrs = [
    'data-src',
    'data-original',
    'data-lazy-src',
    'data-bg',
    'data-cover',
    'data-image',
    'data-url',
  ];

  /// 清理候选标题并返回第一个有效标题；全部无效时返回空字符串。
  @visibleForTesting
  static String bestTitle(Iterable<String> candidates) {
    for (final raw in candidates) {
      var text = SourceUtils.normalizeSpace(raw);
      if (text.isEmpty) continue;
      text = text.replaceFirst(_altSuffixRe, '').trim();
      if (text.isEmpty) continue;
      if (_navTexts.contains(text)) continue;
      if (text.contains('Created with Sketch') || text.length > 120) {
        continue;
      }
      if (_genericChapterRe.hasMatch(text) || _numericOnlyRe.hasMatch(text)) {
        continue;
      }
      return text;
    }
    return '';
  }

  /// 解析搜索结果页 HTML 为漫画卡片列表（去重、保持顺序、最多 120 条）。
  @visibleForTesting
  static List<SourceComicSummary> parseSearchHtml(String html, String pageUrl) {
    final doc = SourceUtils.parseHtml(html);
    final baseHost = Uri.tryParse(pageUrl)?.host.toLowerCase() ?? '';
    final baseNoWww = baseHost.startsWith('www.')
        ? baseHost.substring(4)
        : baseHost;
    final records = <String, ({String title, String cover})>{};
    final order = <String>[];

    for (final anchor in doc.querySelectorAll('a[href]')) {
      final href =
          (anchor.attributes['href'] ?? anchor.attributes['data-href'] ?? '')
              .trim();
      if (href.isEmpty) continue;
      final absolute = SourceUtils.absoluteUrl(pageUrl, href);
      if (absolute == null) continue;
      final uri = Uri.tryParse(absolute);
      if (uri == null) continue;
      final scheme = uri.scheme.toLowerCase();
      if (scheme != 'http' && scheme != 'https') continue;
      final host = uri.host.toLowerCase();
      if (baseNoWww.isNotEmpty) {
        final hostAllowed =
            host == baseHost ||
            host == baseNoWww ||
            host.endsWith('.$baseNoWww');
        if (!hostAllowed) continue;
      }
      if (!absolute.contains('/comic/')) continue;
      if (!_comicLinkRe.hasMatch(absolute)) continue;
      if (_excludedLinkTokens.any(absolute.contains)) continue;

      final cover = _extractCardCover(anchor, pageUrl);
      final title = bestTitle(_cardTitleCandidates(anchor));

      final existing = records[absolute];
      if (existing == null) {
        if (title.isEmpty && cover.isEmpty) continue;
        records[absolute] = (title: title, cover: cover);
        order.add(absolute);
      } else {
        final mergedTitle = existing.title.isEmpty ? title : existing.title;
        final mergedCover = existing.cover.isEmpty ? cover : existing.cover;
        records[absolute] = (title: mergedTitle, cover: mergedCover);
      }
    }

    final cards = <SourceComicSummary>[];
    for (final url in order) {
      final record = records[url]!;
      if (record.title.isEmpty) continue;
      if (record.cover.isEmpty) continue;
      cards.add(
        SourceComicSummary(
          id: url,
          title: record.title,
          coverUrl: record.cover,
        ),
      );
      if (cards.length >= _kMaxSearchItems) break;
    }
    return cards;
  }

  static List<String> _cardTitleCandidates(Element anchor) {
    final values = <String>[];
    for (final el in anchor.querySelectorAll('*')) {
      if (_hasAnyClassToken(el, const {'title', 'name', 'itemTitle'})) {
        values.add(el.text);
      }
    }
    final anchorTitle = anchor.attributes['title'] ?? '';
    values.add(anchorTitle);
    values.add(anchor.attributes['aria-label'] ?? '');
    values.add(anchorTitle);

    var imageCount = 0;
    for (final el in anchor.querySelectorAll('*')) {
      final tag = el.localName?.toLowerCase();
      final hasAlt = (el.attributes['alt'] ?? '').isNotEmpty;
      final isRoleImage =
          el.attributes['role'] == 'img' &&
          (el.attributes['title'] ?? '').isNotEmpty;
      if (((tag == 'img' || tag == 'amp-img') && hasAlt) || isRoleImage) {
        values.add(el.attributes['alt'] ?? el.attributes['title'] ?? '');
        imageCount++;
        if (imageCount >= 2) break;
      }
    }
    values.add(anchor.text);
    return values;
  }

  static String _extractCardCover(Element anchor, String baseUrl) {
    final directValues = _extractCoverAttrValues(anchor);
    final candidates = <Element>[];
    for (final el in anchor.querySelectorAll('*')) {
      final hasDataAttr =
          el.attributes.containsKey('data-src') ||
          el.attributes.containsKey('data-original') ||
          el.attributes.containsKey('data-lazy-src') ||
          el.attributes.containsKey('data-bg') ||
          el.attributes.containsKey('data-cover') ||
          el.attributes.containsKey('data-image') ||
          _classContains(el, 'lazy');
      if (hasDataAttr) candidates.add(el);
    }
    for (final el in anchor.querySelectorAll('*')) {
      final tag = el.localName?.toLowerCase();
      if (tag == 'img' || tag == 'amp-img') candidates.add(el);
    }
    for (final el in candidates) {
      for (final value in _extractCoverAttrValues(el)) {
        final url = _validCoverUrl(value, baseUrl);
        if (url != null) return url;
      }
    }
    for (final value in directValues) {
      final url = _validCoverUrl(value, baseUrl);
      if (url != null) return url;
    }
    return '';
  }

  static List<String> _extractCoverAttrValues(Element element) {
    final values = <String>[];
    final attrs = <String>[..._coverAttrs, 'srcset', 'src'];
    for (final attr in attrs) {
      var value = (element.attributes[attr] ?? '').trim();
      if (value.isEmpty) continue;
      if (attr == 'srcset') {
        value = value.split(',').first.trim();
        value = value.split(RegExp(r'\s+')).first.trim();
      }
      if (value.isNotEmpty) values.add(value);
    }
    final style = element.attributes['style'] ?? '';
    final match = _styleUrlRe.firstMatch(style);
    if (match != null) {
      final url = (match.group(1) ?? '').trim();
      if (url.isNotEmpty && !url.toLowerCase().startsWith('data:')) {
        values.insert(0, url);
      }
    }
    return values;
  }

  static bool _isBadCover(String value) {
    if (value.isEmpty) return true;
    if (_badCoverRe.hasMatch(value)) return true;
    var path = value.split('?').first;
    path = path.replaceFirst(RegExp(r'/+$'), '');
    final segments = path.split('/');
    final name = segments.isEmpty ? '' : segments.last;
    if (_logoBasenameRe.hasMatch(name)) return true;
    return name.toLowerCase().contains('logo');
  }

  static String? _validCoverUrl(String raw, String baseUrl) {
    final value = raw.trim();
    if (value.isEmpty || _isBadCover(value)) return null;
    return SourceUtils.absoluteUrl(baseUrl, value);
  }

  // ---------------------------------------------------------------------------
  // 详情解析
  // ---------------------------------------------------------------------------

  static final RegExp _lockedTextRe = RegExp(
    r'会员专享|K币|付费|VIP|锁定',
    caseSensitive: false,
  );
  static final RegExp _chapterDateRe = RegExp(r'\d{4}-\d{2}-\d{2}.*$');
  static final RegExp _chapterSuffixRe = RegExp(
    r'\s*(?:会员专享|免费|K币|尊享特权|上次读到这里|继续阅读|\d+(?:\.\d+)?\s*K币).*$',
  );
  static final RegExp _leadingDigitsRe = RegExp(r'^\d+\s*');

  /// 章节文本是否表示锁定/付费。
  @visibleForTesting
  static bool isLockedChapterText(String rawText) =>
      _lockedTextRe.hasMatch(SourceUtils.normalizeSpace(rawText));

  /// 清理章节标题；[txTitle] 非空时优先使用 `.tx b` 文本。
  @visibleForTesting
  static String parseChapterTitle({
    required String rawText,
    String? txTitle,
    required int chapterNumber,
  }) {
    var cleaned = txTitle != null
        ? SourceUtils.normalizeSpace(txTitle)
        : SourceUtils.normalizeSpace(
            rawText,
          ).replaceFirst(_leadingDigitsRe, '');
    cleaned = cleaned.replaceFirst(_chapterDateRe, '');
    cleaned = _trimTitlePunctuation(cleaned);
    cleaned = cleaned.replaceFirst(_chapterSuffixRe, '');
    cleaned = _trimTitlePunctuation(cleaned);
    if (cleaned.isEmpty) cleaned = '第$chapterNumber话';
    return cleaned;
  }

  static String _trimTitlePunctuation(String value) {
    return value
        .replaceFirst(RegExp(r'^[ ·-]+'), '')
        .replaceFirst(RegExp(r'[ ·-]+$'), '');
  }

  /// 解析漫画详情页（标题/封面/简介/标签/章节列表）。
  @visibleForTesting
  static SourceComicDetail parseDetailHtml(
    String html,
    String detailUrl, {
    String cookie = '',
  }) {
    final doc = SourceUtils.parseHtml(html);

    var title = '';
    final h1 = doc.querySelector('h1');
    if (h1 != null) {
      title = SourceUtils.normalizeSpace(h1.text);
    }
    if (title.isEmpty) {
      title = _metaContent(doc, 'property', 'og:title').trim();
    }

    final coverUrl = _extractDetailCover(doc);
    var description = _metaContent(doc, 'property', 'og:description').trim();
    if (description.isEmpty) {
      description = _metaContent(doc, 'name', 'description').trim();
    }

    final tags = <String>[];
    for (final el in doc.querySelectorAll('a.tag, span.tag')) {
      final text = SourceUtils.normalizeSpace(el.text);
      if (text.isNotEmpty && !tags.contains(text)) tags.add(text);
    }

    final slug = _lastPathSegment(detailUrl);
    final anchors = <Element>[];
    for (final a in doc.querySelectorAll('a[href]')) {
      if (_classContains(a, 'ep')) anchors.add(a);
    }

    final memberAccess =
        cookie.trim().isNotEmpty &&
        anchors.any((a) => SourceUtils.normalizeSpace(a.text).contains('尊享特权'));

    final parsed =
        <({int number, int pos, String url, String title, bool locked})>[];
    final seen = <String>{};
    for (final anchor in anchors) {
      final href = (anchor.attributes['href'] ?? '').trim();
      if (href.isEmpty) continue;
      final number = _parseChapterNumber(href, slug);
      if (number == null) continue;
      final chapterUrl = SourceUtils.absoluteUrl(detailUrl, href);
      if (chapterUrl == null) continue;
      if (!seen.add(chapterUrl)) continue;

      final rawText = SourceUtils.normalizeSpace(anchor.text);
      var locked = _lockedTextRe.hasMatch(rawText);
      if (memberAccess && rawText.contains('会员专享') && !rawText.contains('K币')) {
        locked = false;
      }
      final chapterTitle = parseChapterTitle(
        rawText: rawText,
        txTitle: _extractTxTitle(anchor),
        chapterNumber: number,
      );
      parsed.add((
        number: number,
        pos: parsed.length,
        url: chapterUrl,
        title: chapterTitle,
        locked: locked,
      ));
    }

    parsed.sort((a, b) {
      final byNumber = a.number.compareTo(b.number);
      return byNumber != 0 ? byNumber : a.pos.compareTo(b.pos);
    });

    final chapters = <SourceChapter>[];
    for (var i = 0; i < parsed.length; i++) {
      final item = parsed[i];
      chapters.add(
        SourceChapter(
          id: item.url,
          title: item.title,
          index: i + 1,
          locked: item.locked,
          imageCount: 0,
        ),
      );
    }

    return SourceComicDetail(
      id: detailUrl,
      title: title,
      author: '',
      coverUrl: coverUrl,
      description: description,
      tags: tags,
      chapters: chapters,
    );
  }

  static String _metaContent(Document doc, String attr, String value) {
    final meta = doc.querySelector('meta[$attr="$value"]');
    return meta?.attributes['content'] ?? '';
  }

  static String _extractDetailCover(Document doc) {
    String? found;
    for (final img in doc.querySelectorAll('img')) {
      if (_classContains(img, 'cm_cover')) {
        final value = (img.attributes['data-src'] ?? '').trim();
        if (value.isNotEmpty) {
          found = value;
          break;
        }
      }
    }
    if (found == null) {
      for (final img in doc.querySelectorAll('img')) {
        if (_classContains(img, 'encrypted-image')) {
          final value = (img.attributes['data-src'] ?? '').trim();
          if (value.contains('/image/cover/')) {
            found = value;
            break;
          }
        }
      }
    }
    if (found == null) {
      final meta = doc.querySelector('meta[property="og:image"]');
      final value = (meta?.attributes['content'] ?? '').trim();
      if (value.isNotEmpty) found = value;
    }
    if (found == null) return '';
    return SourceUtils.absoluteUrl(_kBaseUrl, found) ?? '';
  }

  static int? _parseChapterNumber(String href, String slug) {
    if (slug.isNotEmpty) {
      final match = RegExp(
        '/comic/${RegExp.escape(slug)}/(\\d+)/?\$',
      ).firstMatch(href);
      if (match != null) return int.tryParse(match.group(1)!);
    }
    final fallback = RegExp(r'/comic/[^/]+/(\d+)/?$').firstMatch(href);
    if (fallback != null) return int.tryParse(fallback.group(1)!);
    return null;
  }

  static String _lastPathSegment(String url) {
    try {
      final segments = Uri.parse(
        url,
      ).pathSegments.where((s) => s.isNotEmpty).toList();
      return segments.isEmpty ? '' : segments.last;
    } catch (_) {
      return '';
    }
  }

  /// 按 Python 爬虫规则提取章节锚点内 `.tx` 下第一个 `<b>` 的首个文本节点。
  static String? _extractTxTitle(Element anchor) {
    for (final el in anchor.querySelectorAll('*')) {
      if (!_hasClassToken(el, 'tx')) continue;
      for (final b in el.querySelectorAll('b')) {
        final textNode = _firstTextNode(b);
        if (textNode != null) return SourceUtils.normalizeSpace(textNode);
      }
    }
    return null;
  }

  static String? _firstTextNode(Node node) {
    for (final child in node.nodes) {
      if (child is Text) return child.data;
      final nested = _firstTextNode(child);
      if (nested != null) return nested;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // 章节页面解析与密钥解包
  // ---------------------------------------------------------------------------

  static bool _hasPaywall(Document doc, String html) {
    if (html.contains('试看结束')) return true;
    for (final el in doc.querySelectorAll('*')) {
      if (_classContains(el, 'paycard')) return true;
    }
    return false;
  }

  /// 是否存在付费/试看结束拦截。
  @visibleForTesting
  static bool hasPaywallHtml(String html) {
    final doc = SourceUtils.parseHtml(html);
    return _hasPaywall(doc, html);
  }

  /// 从章节页 HTML 提取图片地址（绝对化、去重、排除 placeholder）。
  @visibleForTesting
  static List<String> extractChapterImageUrls(String html, String chapterUrl) {
    final doc = SourceUtils.parseHtml(html);
    return _extractChapterImageUrls(doc, chapterUrl);
  }

  static List<String> _extractChapterImageUrls(
    Document doc,
    String chapterUrl,
  ) {
    final primary = <String>[];
    for (final div in doc.querySelectorAll('div')) {
      if (!_classContains(div, 'reader')) continue;
      for (final img in div.querySelectorAll('img')) {
        final value = img.attributes['data-src'];
        if (value != null) primary.add(value);
      }
    }
    final rawUrls = primary.isNotEmpty ? primary : _fallbackImageUrls(doc);

    final cleaned = <String>[];
    final seen = <String>{};
    for (final rawValue in rawUrls) {
      final value = rawValue.trim();
      if (value.isEmpty) continue;
      final absolute = SourceUtils.absoluteUrl(chapterUrl, value);
      if (absolute == null) continue;
      if (absolute.toLowerCase().contains('placeholder')) continue;
      if (!seen.add(absolute)) continue;
      cleaned.add(absolute);
    }
    return cleaned;
  }

  static List<String> _fallbackImageUrls(Document doc) {
    final result = <String>[];
    for (final img in doc.querySelectorAll('img')) {
      final value = img.attributes['data-src'];
      if (value == null) continue;
      if (value.contains('/image/comic/')) result.add(value);
    }
    return result;
  }

  Uint8List _chapterKey(Document doc) {
    String? dataK;
    for (final el in doc.querySelectorAll('*')) {
      if (!el.attributes.containsKey('data-k')) continue;
      final value = (el.attributes['data-k'] ?? '').trim();
      if (value.isNotEmpty) {
        dataK = value;
        break;
      }
    }
    if (dataK == null) return _kBaseKey;
    final cached = _keyCache[dataK];
    if (cached != null) return cached;
    final unwrapped = unwrapChapterKey(dataK);
    _keyCache[dataK] = unwrapped;
    return unwrapped;
  }

  /// 使用固定 wrapKey 解包章节作品密钥（`base64(IV || ciphertext)`）。
  @visibleForTesting
  static Uint8List unwrapChapterKey(String packedBase64, {Uint8List? wrapKey}) {
    try {
      final wrapped = _decodeBase64Flexible(packedBase64);
      final unwrapped = SourceUtils.aesCbcDecrypt(
        wrapKey ?? _kWrapKey,
        wrapped,
      );
      if (unwrapped.length != 16) {
        throw SourceException('章节图片密钥长度无效（${unwrapped.length} 字节）');
      }
      return unwrapped;
    } on SourceException catch (e) {
      throw SourceException('章节图片密钥解析失败：${e.message}');
    } catch (e) {
      throw SourceException('章节图片密钥解析失败：$e');
    }
  }

  static Uint8List _decodeBase64Flexible(String text) {
    final compact = text.replaceAll(RegExp(r'\s+'), '');
    final urlsafe = compact.contains('-') || compact.contains('_');
    try {
      return SourceUtils.decodeBase64Loose(text, urlsafe: urlsafe);
    } catch (_) {
      return SourceUtils.decodeBase64Loose(text, urlsafe: !urlsafe);
    }
  }

  // ---------------------------------------------------------------------------
  // 图片解密
  // ---------------------------------------------------------------------------

  /// 解密图片字节：始终按 `IV(16 字节) + AES-CBC/PKCS7 密文` 解密，不透传明文。
  @visibleForTesting
  static Uint8List decryptImageBytes(Uint8List key, Uint8List data) {
    if (data.isEmpty) {
      throw const SourceException('图片数据为空');
    }
    Uint8List decrypted;
    try {
      decrypted = SourceUtils.aesCbcDecrypt(key, data);
    } on SourceException catch (e) {
      throw SourceException('图片解密失败：${e.message}');
    } catch (e) {
      throw SourceException('图片解密失败：$e');
    }
    if (!SourceUtils.hasImageMagic(decrypted)) {
      throw const SourceException('图片解密失败：解密结果不是有效图片');
    }
    return decrypted;
  }

  /// 默认图片密钥（16 字节原始字节）。
  @visibleForTesting
  static Uint8List get baseKeyBytes => Uint8List.fromList(_kBaseKey);

  /// 密钥解包用的 wrapKey（16 字节原始字节）。
  @visibleForTesting
  static Uint8List get wrapKeyBytes => Uint8List.fromList(_kWrapKey);

  // ---------------------------------------------------------------------------
  // DOM 辅助
  // ---------------------------------------------------------------------------

  static String _classAttr(Element e) => e.attributes['class'] ?? '';

  static bool _classContains(Element e, String token) =>
      _classAttr(e).contains(token);

  static bool _hasClassToken(Element e, String token) {
    final cls = _classAttr(e).trim();
    if (cls.isEmpty) return false;
    return cls.split(RegExp(r'\s+')).any((part) => part == token);
  }

  static bool _hasAnyClassToken(Element e, Set<String> tokens) {
    final cls = _classAttr(e).trim();
    if (cls.isEmpty) return false;
    return cls.split(RegExp(r'\s+')).any(tokens.contains);
  }
}
