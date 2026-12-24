import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/sources/tencent_js_eval.dart';
import 'package:comic/core/sources/tencent_source.dart';

void main() {
  group('Tencent JS nonce evaluator', () {
    test('handles Python test vectors', () {
      expect(evalTencentNonceExpr("'' + 'abc123'"), 'abc123');
      expect(
        evalTencentNonceExpr(
          '"4e8e9" + (+eval("6")).toString() + "d" + (+eval("5&5")).toString()',
        ),
        '4e8e96d5',
      );
      expect(
        evalTencentNonceExpr('"b2" + (+eval("!!1+!1+!!2+1")).toString() + "z"'),
        'b23z',
      );
      expect(
        evalTencentNonceExpr(
          '"a" + (+eval("1 - !!document.children")).toString() + "b"',
        ),
        'a0b',
      );
      expect(
        evalTencentNonceExpr(
          '"x" + (+eval("Math.round(.5) + ~~1.6")).toString() + "y"',
        ),
        'x2y',
      );
      expect(
        evalTencentNonceExpr(
          '"p" + (+eval("\'1\'.charCodeAt() - 45")).toString() + "q"',
        ),
        'p4q',
      );
      expect(
        evalTencentNonceExpr(
          '"m" + (+eval("\'123\'.substring(2)")).toString() + "n"',
        ),
        'm3n',
      );
    });

    test('handles live page style expressions', () {
      expect(
        evalTencentNonceExpr(
          '"cf64d7dd94d" + (+eval("2+3")).toString() + "f3df588ecd528a" + (+eval("2")).toString() + "e04f5"',
        ),
        'cf64d7dd94d5f3df588ecd528a2e04f5',
      );
    });
  });

  group('Tencent DATA decode', () {
    test('removes chars per nonce and decodes JSON', () {
      // JSON: {"picture":[{"url":"https://ac.qq.com/a.jpg"}]}
      const json = '{"picture":[{"url":"https://ac.qq.com/a.jpg"}]}';
      final b64 = _b64(json.codeUnits);
      // nonce `2ab`: remove 2 chars at index 2 (reverse only one segment)
      final chars = b64.split('');
      chars.insert(2, 'XX');
      final data = chars.join();
      expect(TencentSource.decodeTencentData(data, '2ab'), [
        'https://ac.qq.com/a.jpg',
      ]);
    });
  });
}

String _b64(List<int> bytes) {
  const table =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  final out = StringBuffer();
  for (var i = 0; i < bytes.length; i += 3) {
    final b0 = bytes[i];
    final has1 = i + 1 < bytes.length;
    final has2 = i + 2 < bytes.length;
    final b1 = has1 ? bytes[i + 1] : 0;
    final b2 = has2 ? bytes[i + 2] : 0;
    final n = (b0 << 16) | (b1 << 8) | b2;
    out.write(table[(n >> 18) & 63]);
    out.write(table[(n >> 12) & 63]);
    out.write(has1 ? table[(n >> 6) & 63] : '=');
    out.write(has2 ? table[n & 63] : '=');
  }
  return out.toString();
}
