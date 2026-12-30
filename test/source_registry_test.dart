import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/sources/source_registry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('source registry entries are valid and unique', () async {
    await SourceRegistry.ensureLoaded(force: true);
    final sources = SourceRegistry.all;
    expect(sources, isNotEmpty);
    final ids = <String>{};
    final names = <String>{};
    for (final s in sources) {
      expect(s.id, isNotEmpty);
      expect(s.name, isNotEmpty);
      expect(s.baseUrl, startsWith('http'));
      expect(ids.add(s.id), isTrue, reason: 'duplicate source id ${s.id}');
      expect(
        names.add(s.name),
        isTrue,
        reason: 'duplicate source name ${s.name}',
      );
      expect(s.imageReferer, isNotEmpty);
      expect(s.imageHeaders, isNotEmpty);
    }
    expect(
      sources.map((s) => s.id),
      unorderedEquals(<String>[
        'manwa1',
        'manwa2',
        'manwa3',
        'caigle',
        'wmh',
        'baozimh',
        'gmh',
        'haoduoman',
        'haoguoman8_crawler',
        'dumanwu',
      ]),
    );
  });
}
