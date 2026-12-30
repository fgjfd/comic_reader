import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comic/core/sources/script_source.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() {
    // flutter_test 默认安装假 HttpClient，这里使用本地 HttpServer 验证真实请求。
    HttpOverrides.global = null;
  });

  test('dumanwu 解包 eval + XOR + Base64 图片列表', () async {
    const key = 'md496952';
    final pages = <String>[
      'https://p1.example.com/a.jpg',
      'https://p2.example.com/b.jpg',
    ];
    final inner = utf8.encode(base64Encode(utf8.encode(jsonEncode(pages))));
    final xored = Uint8List.fromList(inner);
    final keyBytes = utf8.encode(key);
    for (var i = 0; i < xored.length; i++) {
      xored[i] ^= keyBytes[i % keyBytes.length];
    }
    final payload = base64Encode(xored);

    final packed =
        'eval(function(p,a,c,k,e,d){e=function(c){return c};'
        "if(!''.replace(/^/,String)){while(c--){d[c]=k[c]||c}"
        "k=[function(e){return d[e]}];e=function(){return'\\\\w+'};c=1};"
        "while(c--){if(k[c]){p=p.replace(new RegExp('\\\\b'+e(c)+'\\\\b','g'),k[c])}}"
        "return p}('0 1=\"2\"',62,3,'var|__c0rst96|$payload'.split('|'),0,{}))";
    final html =
        '<div class="readerContainer" data-id="2"></div>'
        '<script>$packed</script>';

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      if (req.uri.path == '/chapter') {
        req.response.headers.contentType = ContentType.html;
        req.response.write(html);
      } else {
        req.response.statusCode = HttpStatus.notFound;
      }
      await req.response.close();
    });
    addTearDown(() => server.close(force: true));

    final script = SourceScript.fromJsonString(
      jsonEncode({
        'schema': 1,
        'id': 'dumanwu_unit',
        'name': '读漫屋单测',
        'baseUrl': 'http://127.0.0.1:${server.port}/',
        'search': <String, dynamic>{},
        'detail': <String, dynamic>{},
        'images': {
          'request': {
            'url': '{{id}}',
            'format': 'html',
            'timeoutSeconds': 5,
            'retries': 0,
          },
          'embedded': {
            'type': 'dumanwu-reader',
            'readerIdPattern': 'readerContainer[^>]*data-id="(\\d+)"',
            'xorKeys': ['smkhy258', 'smkd95fv', 'md496952'],
            'payloadPattern': 'var\\s+__c0rst96\\s*=\\s*["\']([^"\']+)["\']',
          },
        },
      }),
    );
    final source = ScriptComicSource(script);
    final images = await source.getChapterImages('chapter');
    expect(images.map((e) => e.url).toList(), pages);
  });
}
