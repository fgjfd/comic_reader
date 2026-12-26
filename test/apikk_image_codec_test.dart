import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/sources/script_source.dart';

ScriptComicSource _source() {
  final script = SourceScript.fromJsonString(
    '{"schema":1,"id":"apikk_test","name":"apikk","baseUrl":"https://example.com/","search":{},"detail":{},"images":{}}',
  );
  return ScriptComicSource(script);
}

const _altAlphabet =
    '_-9876543210abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';
const _stdAlphabet =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

String _encodePayload(
  List<Map<String, dynamic>> rows, {
  bool alternative = false,
}) {
  final encodedJson = base64Url
      .encode(utf8.encode(jsonEncode(rows)))
      .replaceAll('=', '');
  final mappedChars = encodedJson.split('').map((ch) {
    final idx = _stdAlphabet.indexOf(ch);
    return _altAlphabet[idx];
  }).join();

  // 与解码器相同的 7 字符分块反转（对合操作）。
  final chunks = <String>[];
  for (var start = 0; start < mappedChars.length; start += 7) {
    var chunk = mappedChars.substring(
      start,
      start + 7 > mappedChars.length ? mappedChars.length : start + 7,
    );
    if ((start ~/ 7) % 2 == 1) chunk = chunk.split('').reversed.join();
    chunks.add(chunk);
  }
  final combined = chunks.join();
  final total = combined.length;
  final q = total ~/ 3;
  final r = total % 3;
  final int lenA;
  final int lenB;
  final int lenC;
  if (r == 0) {
    lenA = q;
    lenB = q;
    lenC = q;
  } else if (r == 1) {
    if (alternative) {
      lenA = q + 1;
      lenB = q;
      lenC = q;
    } else {
      lenA = q;
      lenB = q + 1;
      lenC = q;
    }
  } else {
    if (alternative) {
      lenA = q + 1;
      lenB = q + 1;
      lenC = q;
    } else {
      lenA = q;
      lenB = q + 1;
      lenC = q + 1;
    }
  }
  final segC = combined.substring(0, lenC);
  final segA = combined.substring(lenC, lenC + lenA);
  final segB = combined.substring(lenC + lenA);
  if (segA.length != lenA || segB.length != lenB || segC.length != lenC) {
    throw StateError('invalid segment lengths');
  }
  return 'J7r${segA}kD${segB}W4s$segC'
      'nQ';
}

void main() {
  test('J7r 图片列表解码兼容 3 种段长分布', () {
    final source = _source();
    final seenRemainders = <int>{};
    for (var padding = 0; padding < 12; padding++) {
      final rows = [
        {
          'order': 2,
          'url': 'https://cdn.example.com/page_${'a' * padding}_2.webp',
        },
        {'order': 1, 'url': 'https://cdn.example.com/page_1.webp'},
      ];
      for (final alternative in [false, true]) {
        final encoded = _encodePayload(rows, alternative: alternative);
        final middleLen = encoded.length - 5;
        seenRemainders.add((middleLen - 5) % 3);
        final decoded = source.debugDecodeApikkImagePayload(encoded);
        expect(decoded, [
          'https://cdn.example.com/page_1.webp',
          'https://cdn.example.com/page_${'a' * padding}_2.webp',
        ]);
      }
    }
    expect(seenRemainders, {0, 1, 2});
  });

  test('J7r 数据区自带 kD / W4s 时仍能定位真实分隔符', () {
    final source = _source();
    final rows = [
      {
        'url':
            'https://cdn.example.com/'
            'kD-W4s-kD-W4s-abcdefghijklmnopqrstuvwxyz0123456789.webp',
      },
    ];
    for (final padding in [0, 1, 2]) {
      final paddedRows = [
        {'url': '${rows.first['url']}${'x' * padding}'},
      ];
      final encoded = _encodePayload(paddedRows);
      expect(source.debugDecodeApikkImagePayload(encoded), [
        paddedRows.first['url'],
      ]);
    }
  });
}
