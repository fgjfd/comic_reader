import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/utils/comic_image_filter.dart';

void main() {
  group('ComicImageFilter', () {
    test('returns null when all adjustments are default', () {
      expect(
        ComicImageFilter.build(
          brightness: 0,
          contrast: 1,
          saturation: 1,
          grayscale: false,
          invert: false,
        ),
        isNull,
      );
      expect(
        ComicImageFilter.isDefault(
          brightness: 0,
          contrast: 1,
          saturation: 1,
          grayscale: false,
          invert: false,
        ),
        isTrue,
      );
    });

    test('builds filter for any non-default adjustment', () {
      final cases = <Map<String, Object>>[
        {
          'brightness': 0.2,
          'contrast': 1.0,
          'saturation': 1.0,
          'grayscale': false,
          'invert': false,
        },
        {
          'brightness': 0.0,
          'contrast': 1.2,
          'saturation': 1.0,
          'grayscale': false,
          'invert': false,
        },
        {
          'brightness': 0.0,
          'contrast': 1.0,
          'saturation': 0.5,
          'grayscale': false,
          'invert': false,
        },
        {
          'brightness': 0.0,
          'contrast': 1.0,
          'saturation': 1.0,
          'grayscale': true,
          'invert': false,
        },
        {
          'brightness': 0.0,
          'contrast': 1.0,
          'saturation': 1.0,
          'grayscale': false,
          'invert': true,
        },
      ];
      for (final c in cases) {
        expect(
          ComicImageFilter.build(
            brightness: c['brightness'] as double,
            contrast: c['contrast'] as double,
            saturation: c['saturation'] as double,
            grayscale: c['grayscale'] as bool,
            invert: c['invert'] as bool,
          ),
          isNotNull,
          reason: 'filter should be built for $c',
        );
      }
    });

    test('grayscale overrides saturation', () {
      expect(
        ComicImageFilter.isDefault(
          brightness: 0,
          contrast: 1,
          saturation: 1,
          grayscale: true,
          invert: false,
        ),
        isFalse,
      );
      expect(
        ComicImageFilter.build(
          brightness: 0,
          contrast: 1,
          saturation: 2,
          grayscale: true,
          invert: false,
        ),
        isNotNull,
      );
    });
  });
}
