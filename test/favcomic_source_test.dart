import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comic/core/sources/comic_source.dart';
import 'package:comic/core/sources/favcomic_source.dart';
import 'package:comic/core/sources/source_utils.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_test/flutter_test.dart';

Uint8List _buildWebpPayload() {
  return Uint8List.fromList([
    0x52, 0x49, 0x46, 0x46, // 'RIFF'
    0x1A, 0x00, 0x00, 0x00, // 文件长度占位
    0x57, 0x45, 0x42, 0x50, // 'WEBP'
    0x56, 0x50, 0x38, 0x20, // 'VP8 '
    0x0A, 0x00, 0x00, 0x00, // 块长度
    0x00, 0x00, 0x00, 0x00,
    0x9D, 0x01, 0x2A,
    0x10, 0x00, 0x10, 0x00,
  ]);
}

Uint8List _buildJpegPayload() {
  return Uint8List.fromList([
    0xFF, 0xD8, 0xFF, 0xE0, // SOI + APP0
    0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01,
    0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00,
    0xFF, 0xD9, // EOI
  ]);
}

Uint8List _buildPngPayload() {
  return Uint8List.fromList([
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
    0x00,
    0x00,
    0x00,
    0x0D,
    0x49,
    0x48,
    0x44,
    0x52,
  ]);
}

Uint8List _iv(int seed) =>
    Uint8List.fromList(List<int>.generate(16, (i) => (i * 7 + seed) & 0xFF));

/// AES-CBC/PKCS7 加密并返回 `IV(16) || ciphertext`。
Uint8List _aesCbcEncrypt(Uint8List key, Uint8List plaintext, Uint8List iv) {
  final encrypter = enc.Encrypter(
    enc.AES(enc.Key(key), mode: enc.AESMode.cbc, padding: 'PKCS7'),
  );
  final encrypted = encrypter.encryptBytes(plaintext, iv: enc.IV(iv));
  return Uint8List.fromList([...iv, ...encrypted.bytes]);
}

void main() {
  group('FavcomicSource 元数据', () {
    test('源标识与请求头符合约定', () {
      final source = FavcomicSource.instance;
      expect(source.id, 'favcomic');
      expect(source.name, '喜漫漫画');
      expect(source.baseUrl, 'https://www.kutoon.com/');
      expect(source.imageReferer, 'https://www.kutoon.com/');
      expect(FavcomicSource.requiresLogin, isTrue);
      final headers = source.imageHeaders;
      expect(headers['Referer'], 'https://www.kutoon.com/');
      expect(headers['User-Agent'], contains('Mozilla/5.0'));
      expect(headers['User-Agent'], contains('Chrome/120.0.0.0 Safari/537.36'));
      expect(headers['Accept'], contains('image/webp'));
    });
  });

  group('FavcomicSource AES 密钥', () {
    test('base key 与 wrap key 解码后均为 16 字节原始字节', () {
      final base = SourceUtils.decodeBase64Loose('NlgrYjYuRT5ic1hifSs9Tg==');
      expect(base.length, 16);
      expect(base, equals(utf8.encode('6X+b6.E>bsXb}+=N')));
      expect(FavcomicSource.baseKeyBytes, equals(base));

      final wrap = SourceUtils.decodeBase64Loose('TEFXZDZLUGdDek90anhHTg==');
      expect(wrap.length, 16);
      expect(wrap, equals(utf8.encode('LAWd6KPgCzOtjxGN')));
      expect(FavcomicSource.wrapKeyBytes, equals(wrap));
    });

    test('wrapKey 解包的章节密钥可还原（AES-128-CBC/PKCS7，IV 前置）', () {
      final wrapKey = FavcomicSource.wrapKeyBytes;
      final chapterKey = Uint8List.fromList(
        List<int>.generate(16, (i) => (i * 11 + 5) & 0xFF),
      );
      final wrapped = _aesCbcEncrypt(wrapKey, chapterKey, _iv(3));
      final packed = base64Encode(wrapped);

      final unwrapped = FavcomicSource.unwrapChapterKey(packed);
      expect(unwrapped.length, 16);
      expect(unwrapped, equals(chapterKey));
    });

    test('urlsafe/无填充的 data-k 也可解包', () {
      final wrapKey = FavcomicSource.wrapKeyBytes;
      final chapterKey = Uint8List.fromList(
        List<int>.generate(16, (i) => (i * 5 + 9) & 0xFF),
      );
      final wrapped = _aesCbcEncrypt(wrapKey, chapterKey, _iv(9));
      final packed = base64UrlEncode(wrapped).replaceAll('=', '');
      expect(FavcomicSource.unwrapChapterKey(packed), equals(chapterKey));
    });

    test('无效 data-k 抛出中文 SourceException', () {
      expect(
        () => FavcomicSource.unwrapChapterKey('not-valid-base64!!'),
        throwsA(isA<SourceException>()),
      );
      expect(
        () => FavcomicSource.unwrapChapterKey(
          base64Encode(Uint8List.fromList(List<int>.filled(16, 1))),
        ),
        throwsA(isA<SourceException>()),
      );
    });
  });

  group('FavcomicSource.decryptImageBytes', () {
    test('AES-CBC/PKCS7 加密的 WebP/JPEG/PNG 可还原为原始字节', () {
      final key = FavcomicSource.baseKeyBytes;
      for (final payload in [
        _buildWebpPayload(),
        _buildJpegPayload(),
        _buildPngPayload(),
      ]) {
        final encrypted = _aesCbcEncrypt(key, payload, _iv(5));
        expect(encrypted.take(4).toList(), isNot(payload.take(4).toList()));
        expect(
          FavcomicSource.decryptImageBytes(key, encrypted),
          equals(payload),
        );
      }
    });

    test('不 passthrough 明文图片：未加密图像字节抛出异常', () {
      final key = FavcomicSource.baseKeyBytes;
      expect(
        () => FavcomicSource.decryptImageBytes(key, _buildWebpPayload()),
        throwsA(isA<SourceException>()),
      );
      expect(
        () => FavcomicSource.decryptImageBytes(key, _buildJpegPayload()),
        throwsA(isA<SourceException>()),
      );
    });

    test('解密结果不是有效图片时抛出异常', () {
      final key = FavcomicSource.baseKeyBytes;
      final notImage = Uint8List.fromList(utf8.encode('not-an-image-payload'));
      final encrypted = _aesCbcEncrypt(key, notImage, _iv(7));
      expect(
        () => FavcomicSource.decryptImageBytes(key, encrypted),
        throwsA(isA<SourceException>()),
      );
    });

    test('空数据 / 过短密文抛出异常', () {
      final key = FavcomicSource.baseKeyBytes;
      expect(
        () => FavcomicSource.decryptImageBytes(key, Uint8List(0)),
        throwsA(isA<SourceException>()),
      );
      expect(
        () => FavcomicSource.decryptImageBytes(key, Uint8List(20)),
        throwsA(isA<SourceException>()),
      );
    });
  });

  group('FavcomicSource 标题与章节清理', () {
    test('bestTitle 清洗后缀、过滤导航词/章节名/占位文字/超长文本', () {
      expect(FavcomicSource.bestTitle([' 斗破苍穹漫画封面 ']), '斗破苍穹');
      expect(FavcomicSource.bestTitle(['斗罗大陆封面图']), '斗罗大陆');
      expect(FavcomicSource.bestTitle(['首页', '开始阅读', '斗罗大陆']), '斗罗大陆');
      expect(FavcomicSource.bestTitle(['第12话']), '');
      expect(FavcomicSource.bestTitle(['12', '3.5']), '');
      expect(FavcomicSource.bestTitle(['Created with Sketch.']), '');
      expect(FavcomicSource.bestTitle(['x' * 121, '正常标题']), '正常标题');
      expect(FavcomicSource.bestTitle(['   ', '']), '');
    });

    test('isLockedChapterText 识别会员/付费/VIP/锁定（大小写不敏感）', () {
      expect(FavcomicSource.isLockedChapterText('第12话 会员专享'), isTrue);
      expect(FavcomicSource.isLockedChapterText('第12话 0.8 K币'), isTrue);
      expect(FavcomicSource.isLockedChapterText('付费章节'), isTrue);
      expect(FavcomicSource.isLockedChapterText('VIP 章节'), isTrue);
      expect(FavcomicSource.isLockedChapterText('vip 章节'), isTrue);
      expect(FavcomicSource.isLockedChapterText('已锁定'), isTrue);
      expect(FavcomicSource.isLockedChapterText('第1话 免费'), isFalse);
      expect(FavcomicSource.isLockedChapterText('第1话 尊享特权'), isFalse);
    });

    test('parseChapterTitle 清理前缀/日期/状态后缀并兜底', () {
      expect(
        FavcomicSource.parseChapterTitle(
          rawText: '12 第12话 会员专享 上次读到这里',
          chapterNumber: 12,
        ),
        '第12话',
      );
      expect(
        FavcomicSource.parseChapterTitle(
          rawText: '第5话 2024-05-01 12:30',
          chapterNumber: 5,
        ),
        '第5话',
      );
      expect(
        FavcomicSource.parseChapterTitle(
          rawText: 'ignored',
          txTitle: ' 第 7 话 免费 ',
          chapterNumber: 7,
        ),
        '第 7 话',
      );
      expect(
        FavcomicSource.parseChapterTitle(
          rawText: '第9话 · 继续阅读',
          chapterNumber: 9,
        ),
        '第9话',
      );
      expect(
        FavcomicSource.parseChapterTitle(rawText: '会员专享', chapterNumber: 3),
        '第3话',
      );
      expect(
        FavcomicSource.parseChapterTitle(rawText: '  ', chapterNumber: 8),
        '第8话',
      );
    });
  });

  group('FavcomicSource 搜索卡片解析', () {
    const searchHtml = '''
<html><body>
<a href="/comic/demo/"><span class="title">斗破苍穹漫画封面</span><img data-src="/image/cover/demo.webp"></a>
<a href="/comic/demo/">重复项</a>
<a href="/search?keyword=x"><span class="title">搜索</span><img src="/x.jpg"></a>
<a href="https://evil.example.com/comic/bad/"><span class="title">站外</span><img src="/b.jpg"></a>
<a href="/comic/no-cover/"><span class="title">无封面</span></a>
<a href="/comic/alt-title/"><img src="/image/cover/alt.webp" alt="图集漫画封面"></a>
<a href="/comic/lazy/"><div class="cover lazy" style="background-image:url('/image/cover/lazy.jpg')"></div><span class="name">懒加载</span></a>
<a href="/comic/srcset/"><img srcset="/image/cover/small.webp 1x, /image/cover/big.webp 2x" src="/image/cover/fallback.webp"><span class="itemTitle">Srcset 标题</span></a>
<a href="/comic/placeholder-only/"><span class="title">占位图</span><img src="/img/placeholder.png"></a>
<a href="/comic/logo-cover/"><span class="title">Logo封面</span><img src="/img/site-logo.png"></a>
</body></html>
''';

    test('解析卡片、去重、过滤与封面/标题候选优先级', () {
      final cards = FavcomicSource.parseSearchHtml(
        searchHtml,
        'https://www.kutoon.com/search?keyword=%E6%96%97%E7%A0%B4',
      );
      expect(cards.map((c) => c.title).toList(), [
        '斗破苍穹',
        '图集',
        '懒加载',
        'Srcset 标题',
      ]);
      expect(cards.map((c) => c.id).toList(), [
        'https://www.kutoon.com/comic/demo/',
        'https://www.kutoon.com/comic/alt-title/',
        'https://www.kutoon.com/comic/lazy/',
        'https://www.kutoon.com/comic/srcset/',
      ]);
      expect(cards.map((c) => c.coverUrl).toList(), [
        'https://www.kutoon.com/image/cover/demo.webp',
        'https://www.kutoon.com/image/cover/alt.webp',
        'https://www.kutoon.com/image/cover/lazy.jpg',
        'https://www.kutoon.com/image/cover/small.webp',
      ]);
    });
  });

  group('FavcomicSource 详情解析', () {
    const detailHtml = '''
<html><head>
<meta property="og:title" content="OG 标题">
<meta property="og:image" content="https://img.kutoon.com/og.jpg">
<meta property="og:description" content="OG 简介">
<meta name="description" content="备用简介">
</head><body>
<h1> 斗破 苍穹 </h1>
<img class="lazy cm_cover" data-src="/image/cover/demo.jpg">
<a class="tag" href="#"> 热血 </a>
<span class="tag"> 冒险 </span>
<a class="tag" href="#">热血</a>
<a class="ep" href="/comic/demo/3">3 第3话 会员专享</a>
<a class="ep" href="/comic/demo/1"><span class="tx"><b>第1话 起点</b></span> 免费</a>
<a class="ep" href="/comic/demo/2">2 第2话 2024-01-02</a>
<a class="ep" href="/comic/demo/2">重复</a>
<a class="ep" href="/comic/demo/about">非章节</a>
<a class="ep" href="/comic/demo/4">4 第4话 0.8 K币 会员专享</a>
</body></html>
''';

    test('解析标题/封面/简介/标签/章节排序与锁定状态', () {
      final detail = FavcomicSource.parseDetailHtml(
        detailHtml,
        'https://www.kutoon.com/comic/demo/',
      );
      expect(detail.id, 'https://www.kutoon.com/comic/demo/');
      expect(detail.title, '斗破 苍穹');
      expect(detail.author, '');
      expect(detail.coverUrl, 'https://www.kutoon.com/image/cover/demo.jpg');
      expect(detail.description, 'OG 简介');
      expect(detail.tags, ['热血', '冒险']);
      expect(detail.chapters.length, 4);
      expect(detail.chapters.map((c) => c.index).toList(), [1, 2, 3, 4]);
      expect(detail.chapters.map((c) => c.title).toList(), [
        '第1话 起点',
        '第2话',
        '第3话',
        '第4话',
      ]);
      expect(detail.chapters.map((c) => c.locked).toList(), [
        false,
        false,
        true,
        true,
      ]);
      expect(detail.chapters.map((c) => c.id).toList(), [
        'https://www.kutoon.com/comic/demo/1',
        'https://www.kutoon.com/comic/demo/2',
        'https://www.kutoon.com/comic/demo/3',
        'https://www.kutoon.com/comic/demo/4',
      ]);
      expect(detail.chapters.every((c) => c.imageCount == 0), isTrue);
    });

    test('无 h1 时回退 og:title，封面优先 encrypted-image，简介回退 name=description', () {
      const fallbackHtml = '''
<html><head>
<meta property="og:title" content="备用标题">
<meta name="description" content="名称简介">
<meta property="og:image" content="/image/cover/og.webp">
</head><body>
<img class="encrypted-image" data-src="/image/cover/enc.jpg">
</body></html>
''';
      final detail = FavcomicSource.parseDetailHtml(
        fallbackHtml,
        'https://www.kutoon.com/comic/fallback/',
      );
      expect(detail.title, '备用标题');
      expect(detail.coverUrl, 'https://www.kutoon.com/image/cover/enc.jpg');
      expect(detail.description, '名称简介');
      expect(detail.chapters, isEmpty);
    });

    test('填写 Cookie 且页面含尊享特权时，会员专享章节解锁（K币章节仍锁定）', () {
      const memberHtml = '''
<html><body>
<a class="ep" href="/comic/demo/1">1 第1话 会员专享</a>
<a class="ep" href="/comic/demo/2">2 第2话 会员专享 尊享特权</a>
<a class="ep" href="/comic/demo/3">3 第3话 会员专享 0.8 K币</a>
</body></html>
''';
      const url = 'https://www.kutoon.com/comic/demo/';
      final guest = FavcomicSource.parseDetailHtml(memberHtml, url);
      expect(guest.chapters.map((c) => c.locked).toList(), [true, true, true]);

      final member = FavcomicSource.parseDetailHtml(
        memberHtml,
        url,
        cookie: 'session=abc',
      );
      expect(member.chapters.map((c) => c.locked).toList(), [
        false,
        false,
        true,
      ]);
    });
  });

  group('FavcomicSource 章节页面解析', () {
    test('paywall 检测：paycard 类或“试看结束”', () {
      expect(
        FavcomicSource.hasPaywallHtml('<div class="paycard">付费</div>'),
        isTrue,
      );
      expect(
        FavcomicSource.hasPaywallHtml('<p class="tip">试看结束，请登录</p>'),
        isTrue,
      );
      expect(
        FavcomicSource.hasPaywallHtml('<div class="reader"><img></div>'),
        isFalse,
      );
    });

    test('优先 reader 内图片，绝对化、去重、排除 placeholder', () {
      const readerHtml = '''
<html><body>
<div class="comic_chapter_box" data-k="ignored-second"></div>
<div class="reader"><img data-src="/image/comic/1.webp"><img data-src="https://cdn.kutoon.com/image/comic/2.webp"><img data-src="/image/comic/placeholder.png"><img data-src="/image/comic/1.webp"></div>
<img data-src="/image/comic/other.webp">
</body></html>
''';
      final urls = FavcomicSource.extractChapterImageUrls(
        readerHtml,
        'https://www.kutoon.com/comic/demo/1',
      );
      expect(urls, [
        'https://www.kutoon.com/image/comic/1.webp',
        'https://cdn.kutoon.com/image/comic/2.webp',
      ]);
    });

    test('无 reader 时回退所有包含 /image/comic/ 的 img[data-src]', () {
      const fallbackHtml = '''
<html><body>
<img data-src="/image/comic/a.jpg">
<img data-src="/other/b.jpg">
<img data-src="/image/comic/a.jpg">
<img src="/image/comic/no-data-src.jpg">
</body></html>
''';
      final urls = FavcomicSource.extractChapterImageUrls(
        fallbackHtml,
        'https://www.kutoon.com/comic/demo/1/',
      );
      expect(urls, ['https://www.kutoon.com/image/comic/a.jpg']);
      expect(
        FavcomicSource.extractChapterImageUrls(
          '<html><body></body></html>',
          'https://www.kutoon.com/comic/demo/1',
        ),
        isEmpty,
      );
    });
  });

  group('FavcomicSource 在线冒烟（默认跳过）', () {
    final live = Platform.environment['FAVCOMIC_LIVE'] == '1';
    test('搜索斗破并尝试读取首个免费章节图片', () async {
      final source = FavcomicSource.instance;
      final keyword = Platform.environment['FAVCOMIC_LIVE_KEYWORD'] ?? '斗破';
      try {
        final results = await source.search(keyword);
        // ignore: avoid_print
        print('LIVE keyword=$keyword search count=${results.length}');
        for (final item in results) {
          // ignore: avoid_print
          print(
            'LIVE result id=${item.id} '
            'title=${item.title} '
            'cover=${item.coverUrl}',
          );
        }
        if (results.isEmpty) return;

        SourceComicDetail? chosen;
        SourceComicDetail? firstDetail;
        for (final item in results.take(6)) {
          final detail = await source.getDetail(item.id);
          firstDetail ??= detail;
          // ignore: avoid_print
          print(
            'LIVE detail title=${detail.title} '
            'cover=${detail.coverUrl} '
            'tags=${detail.tags} '
            'chapters=${detail.chapters.length} '
            'locked=${detail.chapters.where((c) => c.locked).length}',
          );
          for (final ch in detail.chapters.take(8)) {
            // ignore: avoid_print
            print(
              'LIVE chapter idx=${ch.index} locked=${ch.locked} '
              'title=${ch.title} id=${ch.id}',
            );
          }
          if (chosen == null && detail.chapters.any((c) => !c.locked)) {
            chosen = detail;
            break;
          }
        }
        final detail = chosen ?? firstDetail;
        if (detail == null) return;
        final free = detail.chapters.where((c) => !c.locked).toList();
        if (free.isEmpty) {
          // ignore: avoid_print
          print('LIVE no unlocked chapters in tried details');
          return;
        }
        final chapter = free.first;
        // ignore: avoid_print
        print('LIVE try chapter=${chapter.id}');
        final images = await source.getChapterImages(chapter.id);
        // ignore: avoid_print
        print('LIVE images=${images.length}');
        if (images.isNotEmpty) {
          // ignore: avoid_print
          print('LIVE first image url=${images.first.url}');
          final bytes = await source.fetchImageBytes(images.first.url);
          // ignore: avoid_print
          print(
            'LIVE first image bytes=${bytes.length} '
            'magic=${SourceUtils.hasImageMagic(bytes)}',
          );
        }
      } catch (e) {
        // ignore: avoid_print
        print('LIVE ERROR: $e');
      }
    }, skip: live ? false : '设置 FAVCOMIC_LIVE=1 运行在线冒烟测试');
  });
}
