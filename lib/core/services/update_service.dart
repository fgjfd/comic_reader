import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pub_semver/pub_semver.dart';

/// 更新检查/下载/安装异常，message 为可直接展示给用户的中文文案。
class UpdateException implements Exception {
  final String message;
  const UpdateException(this.message);

  @override
  String toString() => message;
}

/// 一个 GitHub Release 中的可安装 APK 资源。
class UpdateAsset {
  final String name;
  final String downloadUrl;
  final int? size;
  final String? digest;

  const UpdateAsset({
    required this.name,
    required this.downloadUrl,
    this.size,
    this.digest,
  });

  Map<String, dynamic> toJson() => {
    'name': name,
    'downloadUrl': downloadUrl,
    'size': size,
    'digest': digest,
  };

  factory UpdateAsset.fromJson(Map<String, dynamic> json) => UpdateAsset(
    name: json['name'] as String? ?? '',
    downloadUrl: json['downloadUrl'] as String? ?? '',
    size: (json['size'] as num?)?.toInt(),
    digest: json['digest'] as String?,
  );
}

/// GitHub 最新 Release 信息。
class UpdateRelease {
  final String tagName;
  final String version;
  final String title;
  final String notes;
  final String htmlUrl;
  final String? publishedAt;
  final UpdateAsset? apk;

  const UpdateRelease({
    required this.tagName,
    required this.version,
    required this.title,
    required this.notes,
    required this.htmlUrl,
    this.publishedAt,
    this.apk,
  });

  Map<String, dynamic> toJson() => {
    'tagName': tagName,
    'version': version,
    'title': title,
    'notes': notes,
    'htmlUrl': htmlUrl,
    'publishedAt': publishedAt,
    'apk': apk?.toJson(),
  };

  factory UpdateRelease.fromJson(Map<String, dynamic> json) => UpdateRelease(
    tagName: json['tagName'] as String? ?? '',
    version: json['version'] as String? ?? '',
    title: json['title'] as String? ?? '',
    notes: json['notes'] as String? ?? '',
    htmlUrl: json['htmlUrl'] as String? ?? '',
    publishedAt: json['publishedAt'] as String?,
    apk: json['apk'] is Map<String, dynamic>
        ? UpdateAsset.fromJson(json['apk'] as Map<String, dynamic>)
        : null,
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

/// 基于 GitHub Releases 的检查更新、下载校验与 APK 安装服务。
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
  static const String _channelName = 'com.example.comic/apk_installer';
  static const Duration _checkInterval = Duration(hours: 12);

  static const MethodChannel _installerChannel = MethodChannel(_channelName);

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

  /// 读取安装包保存目录（Android 缓存目录下的 updates/，FileProvider 已暴露）。
  Future<Directory> _updateDir() async {
    final base = await getTemporaryDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}updates');
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// 下载 APK 到应用缓存目录，返回本地文件。
  ///
  /// [onProgress] 回调已下载字节数与总字节数（总大小未知时为 null）。
  Future<File> downloadApk(
    UpdateRelease release, {
    void Function(int received, int? total)? onProgress,
  }) async {
    final asset = release.apk;
    if (asset == null || asset.downloadUrl.isEmpty) {
      throw const UpdateException('该版本暂未提供安卓安装包');
    }
    final dir = await _updateDir();
    final safeName = asset.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final file = File(
      '${dir.path}${Platform.pathSeparator}${safeName.isEmpty ? 'update.apk' : safeName}',
    );

    // 已下载且完整、校验通过时直接复用，避免重复下载。
    if (file.existsSync() && await _verifyDownloaded(file, asset)) {
      return file;
    }
    if (file.existsSync()) {
      await file.delete();
    }

    final request = http.Request('GET', Uri.parse(asset.downloadUrl));
    request.headers['User-Agent'] = 'JingYue-Reader';
    final client = http.Client();
    IOSink? sink;
    try {
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw UpdateException('下载失败（HTTP ${response.statusCode}）');
      }
      final total = response.contentLength ?? asset.size;
      sink = file.openWrite();
      var received = 0;
      onProgress?.call(0, total);
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 60),
      )) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (total != null && total > 0 && received != total) {
        await file.delete();
        throw const UpdateException('安装包下载不完整，请重试');
      }
      if (!await _verifyDownloaded(file, asset)) {
        await file.delete();
        throw const UpdateException('安装包校验失败，请重试');
      }
      return file;
    } on UpdateException {
      rethrow;
    } catch (e) {
      if (file.existsSync()) {
        try {
          await file.delete();
        } catch (_) {}
      }
      throw UpdateException(_friendlyError(e));
    } finally {
      try {
        await sink?.close();
      } catch (_) {}
      client.close();
    }
  }

  /// 调起系统安装器。
  ///
  /// 返回：`started` = 已调起安装；`permission_required` = 需要用户允许
  /// “安装未知应用”，已跳转系统设置页，返回后再次点击即可。
  Future<String> installApk(File file) async {
    if (!Platform.isAndroid) {
      throw const UpdateException('当前平台不支持应用内安装，请前往 Release 页面下载');
    }
    try {
      final result = await _installerChannel.invokeMethod<String>(
        'installApk',
        {'path': file.path},
      );
      return result ?? 'started';
    } on PlatformException catch (e) {
      throw UpdateException(e.message ?? '调起系统安装器失败');
    } on MissingPluginException {
      throw const UpdateException('当前版本缺少安装组件，请前往 Release 页面下载');
    }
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
      return _parseRelease(data, response.request?.url.toString() ?? '');
    } on UpdateException {
      rethrow;
    } catch (e) {
      throw UpdateException(_friendlyError(e));
    } finally {
      client.close();
    }
  }

  UpdateRelease _parseRelease(Map<String, dynamic> data, String fallbackUrl) {
    final tag = (data['tag_name'] as String? ?? '').trim();
    if (tag.isEmpty) {
      throw const UpdateException('最新版本缺少版本标签');
    }
    final version = normalizeTag(tag);
    final tagVersion = _parseVersion(version);
    if (tagVersion == null) {
      throw UpdateException('无法识别版本号：$tag');
    }

    final assetsJson = data['assets'];
    final assets = <Map<String, dynamic>>[];
    if (assetsJson is List) {
      for (final item in assetsJson) {
        if (item is Map<String, dynamic>) assets.add(item);
      }
    }
    final apks = assets.where((a) {
      final name = (a['name'] as String? ?? '').toLowerCase();
      return name.endsWith('.apk');
    }).toList();

    UpdateAsset? selected;
    if (apks.isNotEmpty) {
      // 本项目只打包 arm64-v8a：优先 arm64 专用包，其次 universal/通用 APK，
      // 最后回退到第一个 APK。
      Map<String, dynamic>? arm64;
      Map<String, dynamic>? universal;
      for (final a in apks) {
        final n = (a['name'] as String? ?? '').toLowerCase();
        if (n.contains('arm64-v8a')) {
          arm64 ??= a;
        } else if (n.contains('universal') ||
            (!n.contains('armeabi') && !n.contains('x86'))) {
          universal ??= a;
        }
      }
      final chosen = arm64 ?? universal ?? apks.first;
      selected = UpdateAsset(
        name: chosen['name'] as String? ?? 'jingyue.apk',
        downloadUrl:
            chosen['browser_download_url'] as String? ??
            chosen['url'] as String? ??
            '',
        size: (chosen['size'] as num?)?.toInt(),
        digest: chosen['digest'] as String?,
      );
    }

    return UpdateRelease(
      tagName: tag,
      version: version,
      title: (data['name'] as String? ?? '').trim().isEmpty
          ? tag
          : (data['name'] as String).trim(),
      notes: (data['body'] as String? ?? '').trim(),
      htmlUrl:
          (data['html_url'] as String? ?? '').trim().isEmpty
              ? fallbackUrl
              : (data['html_url'] as String).trim(),
      publishedAt: data['published_at'] as String?,
      apk: selected,
    );
  }

  Future<bool> _verifyDownloaded(File file, UpdateAsset asset) async {
    try {
      final expectedSize = asset.size;
      if (expectedSize != null &&
          expectedSize > 0 &&
          await file.length() != expectedSize) {
        return false;
      }
      final digest = asset.digest;
      if (digest != null && digest.toLowerCase().startsWith('sha256:')) {
        final expected = digest.substring('sha256:'.length).toLowerCase().trim();
        if (expected.isNotEmpty) {
          final actual = (await sha256.bind(file.openRead()).first).toString();
          if (actual.toLowerCase() != expected) return false;
        }
      }
      return true;
    } catch (_) {
      return false;
    }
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
    if (text.contains('SocketException') || text.contains('Failed host lookup')) {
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
