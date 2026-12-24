import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/themes/app_colors.dart';

void main() {
  test('default light theme uses mainstream near-white + blue palette', () {
    final light = AppColorScheme.forMode(AppThemeMode.light);
    expect(light.scaffoldBackground, const Color(0xFFFEFBFF));
    expect(light.accent, const Color(0xFF0058CA));
    expect(light.comicReaderBackground, const Color(0xFFFFFFFF));
    expect(light.primaryText, const Color(0xFF1B1B1F));
  });

  test('warm presets keep sepia and warm-yellow reading backgrounds', () {
    final sepia = AppColorScheme.forMode(AppThemeMode.sepia);
    expect(sepia.scaffoldBackground, const Color(0xFFFBF0D9));
    expect(sepia.comicReaderBackground, const Color(0xFFFBF0D9));

    final warm = AppColorScheme.forMode(AppThemeMode.lightYellow);
    expect(warm.scaffoldBackground, const Color(0xFFFBF4E4));
    expect(warm.comicReaderBackground, const Color(0xFFFBF4E4));
  });
}
