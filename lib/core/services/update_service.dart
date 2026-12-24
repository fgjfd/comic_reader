import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pub_semver/pub_semver.dart';

/// 更新检查异常，message 为可直接展示给用户的中文文案。
class UpdateException implements Exception {
  final String message;
  const UpdateException(this.message);

  @override
  String toString() => message;
}

/// GitHub 最新 Release 信息（仅用于提醒，不在应用内下载）。
class UpdateRelease {
  final String tagName;
  final String version;
  final String title;
  final String notes;
  final String htmlUrl;
  final String? publishedAt;

  const UpdateRelease({
    required this.tagName,
    required this.version,
    required this.title,
    required this.notes,
    required this.htmlUrl,
    this.publishedAt,
  });

  Map<String, dynamic> toJson() => {
    'tagName': tagName,
    'version': version,
    'title': title,
    'notes': notes,
    'htmlUrl': htmlUrl,
    'publishedAt': publishedAt,
  };

  factory UpdateRelease.fromJson(Map<String, dynamic> json) => UpdateRelease(
    tagName: json['tagName'] as String? ?? '',
    version: json['version'] as String? ?? '',
    title: json['title'] as String? ?? '',
    notes: json['notes'] as String? ?? '',
    htmlUrl: json['htmlUrl'] as String? ?? '',
    publishedAt: json['publishedAt'] as String?,
  );
}

/// 检查更新结果。
class UpdateCheckResult {
  final bool hasUpdate;
  final String currentVersion;
  final String currentBuild;
  final UpdateRelease? release;
  final String? error;

  const UpdateCheckResult({
    required this.hasUpdate,
    required this.currentVersion,
    required this.currentBuild,
    this.release,
    this.error,
  });

  bool get isError => error != null;
  bool get isUpToDate => !hasUpdate && !isError;
  String get currentDisplayVersion =>
      currentBuild.isEmpty ? currentVersion : '$currentVersion+$currentBuild';
}

/// 基于 GitHub Releases 的更新检查服务（只提醒，不下载）。
///
/// 公开仓库无需令牌：未认证请求限制 60 次/小时/IP，因此默认缓存 12 小时，
/// 启动静默检查使用缓存；设置页手动检查会强制访问网络。
class UpdateService {
  static final UpdateService instance = UpdateService._();

  UpdateService._();

  static const String repoOwner = 'fgjfd';
  static const String repoName = 'comic_reader';
  static const String _apiUrl =
      'https://api.github.com/repos/$repoOwner/$repoName/releases/latest';
  static const String _apiVersion = '2026-03-10';
  static const Duration _checkInterval = Duration(hours: 12);

  /// 检查更新。启动静默检查使用 force=false（优先缓存且尊重已跳过版本）；
  /// 设置页手动检查使用 force=true（强制联网并忽略跳过记录）。
  Future<UpdateCheckResult> checkForUpdate({bool force = false}) async {
    final packageInfo = await PackageInfo.fromPlatform();
    final currentVersion = packageInfo.version.trim();
    final currentBuild = packageInfo.buildNumber.trim().isEmpty
        ? ''
        : packageInfo.buildNumber.trim();

    final cache = await _readCache();
    final cacheTime = DateTime.tryParse(cache['checkedAt'] as String? ?? '');

    UpdateRelease? release;
    if (!force &&
        cacheTime != null &&
        DateTime.now().difference(cacheTime) < _checkInterval &&
        cache['release'] is Map<String, dynamic>) {
      release = UpdateRelease.fromJson(
        cache['release'] as Map<String, dynamic>,
      );
      // 缓存来自上次检查；若本次为静默检查且用户已跳过该版本，则不提示。
      if (_sameTag(cache['skippedTag'] as String?, release.tagName)) {
        return UpdateCheckResult(
          hasUpdate: false,
          currentVersion: currentVersion,
          currentBuild: currentBuild,
          release: release,
        );
      }
    } else {
      try {
        release = await _fetchLatestRelease(currentVersion, currentBuild);
        cache['checkedAt'] = DateTime.now().toIso8601String();
        cache['release'] = release.toJson();
        // 新版本发布后，旧的跳过记录不再适用
        if (!_sameTag(cache['skippedTag'] as String?, release.tagName)) {
          cache.remove('skippedTag');
        }
        await _writeCache(cache);
      } on UpdateException catch (e) {
        return UpdateCheckResult(
          hasUpdate: false,
          currentVersion: currentVersion,
          currentBuild: currentBuild,
          error: e.message,
        );
      } catch (e) {
        return UpdateCheckResult(
          hasUpdate: false,
          currentVersion: currentVersion,
          currentBuild: currentBuild,
          error: _friendlyError(e),
        );
      }
    }

    final hasUpdate = _isNewer(release.version, currentVersion);
    return UpdateCheckResult(
      hasUpdate: hasUpdate,
      currentVersion: currentVersion,
      currentBuild: currentBuild,
      release: release,
    );
  }

  /// 跳过某个版本（仅影响启动静默检查，手动检查仍会提示）。
  Future<void> skipVersion(String tagName) async {
    final cache = await _readCache();
    cache['skippedTag'] = tagName;
    await _writeCache(cache);
  }

  Future<UpdateRelease> _fetchLatestRelease(
    String currentVersion,
    String currentBuild,
  ) async {
    final client = http.Client();
    try {
      final response = await client
          .get(
            Uri.parse(_apiUrl),
            headers: {
              'Accept': 'application/vnd.github+json',
              'X-GitHub-Api-Version': _apiVersion,
              'User-Agent': 'JingYue-Reader/$currentVersion+$currentBuild',
            },
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode == 404) {
        throw const UpdateException('未找到可用的发布版本');
      }
      if (response.statusCode == 403 || response.statusCode == 429) {
        throw const UpdateException('GitHub 请求过于频繁，请稍后再试');
      }
      if (response.statusCode != 200) {
        throw UpdateException('检查更新失败（HTTP ${response.statusCode}）');
      }
      final body = utf8.decode(response.bodyBytes);
      final data = jsonDecode(body);
      if (data is! Map<String, dynamic>) {
        throw const UpdateException('GitHub 返回数据格式异常');
      }
      return _parseRelease(data);
    } on UpdateException {
      rethrow;
    } catch (e) {
      throw UpdateException(_friendlyError(e));
    } finally {
      client.close();
    }
  }

  UpdateRelease _parseRelease(Map<String, dynamic> data) {
    final tag = (data['tag_name'] as String? ?? '').trim();
    if (tag.isEmpty) {
      throw const UpdateException('最新版本缺少版本标签');
    }
    final version = normalizeTag(tag);
    final tagVersion = _parseVersion(version);
    if (tagVersion == null) {
      throw UpdateException('无法识别版本号：$tag');
    }

    final htmlUrl = (data['html_url'] as String? ?? '').trim();
    return UpdateRelease(
      tagName: tag,
      version: version,
      title: (data['name'] as String? ?? '').trim().isEmpty
          ? tag
          : (data['name'] as String).trim(),
      notes: (data['body'] as String? ?? '').trim(),
      htmlUrl: htmlUrl.isEmpty
          ? 'https://github.com/$repoOwner/$repoName/releases'
          : htmlUrl,
      publishedAt: data['published_at'] as String?,
    );
  }

  /// 规范化 tag：去掉前缀 v/V，只保留语义化版本部分。
  static String normalizeTag(String tag) {
    var v = tag.trim();
    if (v.startsWith('v') || v.startsWith('V')) v = v.substring(1);
    return v.split('+').first;
  }

  static Version? _parseVersion(String version) {
    try {
      return Version.parse(version);
    } catch (_) {
      return null;
    }
  }

  static bool _isNewer(String releaseVersion, String currentVersion) {
    final a = _parseVersion(normalizeTag(releaseVersion));
    final b = _parseVersion(normalizeTag(currentVersion));
    if (a == null || b == null) return false;
    return a > b;
  }

  static bool _sameTag(String? a, String? b) {
    if (a == null || b == null || a.isEmpty || b.isEmpty) return false;
    return a.trim() == b.trim();
  }

  static String _friendlyError(Object e) {
    if (e is TimeoutException) return '网络连接超时，请检查网络后重试';
    if (e is SocketException) return '网络不可用，请检查网络连接';
    if (e is http.ClientException) return '网络请求失败，请稍后重试';
    if (e is FormatException) return '版本信息解析失败，请稍后重试';
    final text = e.toString();
    if (text.contains('SocketException') ||
        text.contains('Failed host lookup')) {
      return '网络不可用，请检查网络连接';
    }
    return '检查更新失败，请稍后重试';
  }

  Future<Map<String, dynamic>> _readCache() async {
    try {
      final file = await _cacheFile();
      if (!file.existsSync()) return <String, dynamic>{};
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return <String, dynamic>{};
  }

  Future<void> _writeCache(Map<String, dynamic> data) async {
    try {
      final file = await _cacheFile();
      await file.writeAsString(jsonEncode(data));
    } catch (_) {
      // 缓存失败不影响更新功能
    }
  }

  Future<File> _cacheFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}${Platform.pathSeparator}update_cache.json');
  }
}
