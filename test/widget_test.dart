import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/services/update_service.dart';

void main() {
  group('UpdateService', () {
    test('normalizeTag strips leading v and build metadata', () {
      expect(UpdateService.normalizeTag('v1.2.0'), '1.2.0');
      expect(UpdateService.normalizeTag(' V1.2.1+11 '), '1.2.1');
      expect(UpdateService.normalizeTag('1.3.0'), '1.3.0');
      expect(UpdateService.normalizeTag('release-1.0'), 'release-1.0');
    });

    test('UpdateRelease JSON round-trip keeps version and links', () {
      const release = UpdateRelease(
        tagName: 'v1.20.0',
        version: '1.20.0',
        title: '鲸阅 v1.20.0',
        htmlUrl: 'https://github.com/fgjfd/comic_reader/releases/tag/v1.20.0',
        publishedAt: '2026-12-24T00:00:00Z',
      );

      final decoded = UpdateRelease.fromJson(
        jsonDecode(jsonEncode(release.toJson())) as Map<String, dynamic>,
      );

      expect(decoded.tagName, release.tagName);
      expect(decoded.version, release.version);
      expect(decoded.title, release.title);
      expect(decoded.htmlUrl, release.htmlUrl);
      expect(decoded.publishedAt, release.publishedAt);
    });

    test('UpdateCheckResult exposes current display version', () {
      const iface = UpdateCheckResult(
        hasUpdate: false,
        currentVersion: '1.2.0',
        currentBuild: '10',
      );
      expect(iface.isUpToDate, isTrue);
      expect(iface.currentDisplayVersion, '1.2.0+10');
    });
  });
}
