import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

import 'transfer_manager.dart';

class PickedImportFile {
  final String name;
  final int size;

  /// Android SAF content URI（不复制整个文件，支持 >3GB 大文件）
  final String? uri;

  /// 已经是本地可访问路径（桌面端或无需复制的文件）
  final String? path;

  const PickedImportFile({
    required this.name,
    required this.size,
    this.uri,
    this.path,
  });
}

typedef CopyProgressHandler =
    void Function(int copied, int total, String name);

/// 导入文件选择与读取：
/// Android 使用原生 SAF 选择器直接返回 content URI（可选择任意大小文件，
/// 包括超过 3GB 的文件），再由原生分块流式复制到应用缓存并回调真实进度；
/// 其它平台沿用 FilePicker 选择本地文件。
class ImportFilePickerService {
  ImportFilePickerService._();

  static const MethodChannel _channel = MethodChannel(
    'com.example.comic/file_import',
  );
  static const List<String> supportedExtensions = [
    'zip',
    'cbz',
    'epub',
    'pdf',
    'txt',
  ];

  static CopyProgressHandler? _copyProgressHandler;
  static bool _channelHandlerInstalled = false;

  static void _ensureChannelHandler() {
    if (_channelHandlerInstalled) return;
    _channelHandlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'copyProgress') return null;
      final args = call.arguments;
      if (args is Map) {
        final copied =
            int.tryParse(args['copied']?.toString() ?? '') ?? 0;
        final total = int.tryParse(args['total']?.toString() ?? '') ?? -1;
        final name = args['name']?.toString() ?? '';
        _copyProgressHandler?.call(copied, total, name);
      }
      return null;
    });
  }

  static void setCopyProgressHandler(CopyProgressHandler? handler) {
    _ensureChannelHandler();
    _copyProgressHandler = handler;
  }

  static Future<void> cancelCopy() async {
    try {
      await _channel.invokeMethod('cancelCopy');
    } catch (_) {}
  }

  static Future<List<PickedImportFile>> pickFiles() async {
    if (Platform.isAndroid) {
      try {
        try {
          await _channel.invokeMethod('cleanImportCache');
        } catch (_) {}
        final raw = await _channel.invokeMethod<List<dynamic>>('pickFiles');
        if (raw == null) return const [];
        final files = <PickedImportFile>[];
        for (final item in raw) {
          if (item is! Map) continue;
          final uri = item['uri']?.toString() ?? '';
          if (uri.isEmpty) continue;
          files.add(
            PickedImportFile(
              name: item['name']?.toString() ?? '文件',
              size: int.tryParse(item['size']?.toString() ?? '') ?? -1,
              uri: uri,
            ),
          );
        }
        return files;
      } on PlatformException {
        rethrow;
      } catch (_) {
        // 原生通道不可用时回退系统 FilePicker（不支持直接流式读取大文件）
      }
    }

    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: supportedExtensions,
      allowMultiple: true,
    );
    if (result == null) return const [];
    final files = <PickedImportFile>[];
    for (final file in result.files) {
      if (file.path == null) continue;
      files.add(
        PickedImportFile(
          name: file.name,
          size: file.size,
          path: file.path,
        ),
      );
    }
    return files;
  }

  /// 将 SAF content URI 分块复制到应用缓存并返回本地路径；支持进度与取消。
  static Future<String> copyContentToCache(PickedImportFile file) async {
    if (file.path != null && file.path!.isNotEmpty) return file.path!;
    final uri = file.uri;
    if (uri == null || uri.isEmpty) {
      throw const FormatException('文件路径无效');
    }
    try {
      final path = await _channel.invokeMethod<String>('copyUriToCache', {
        'uri': uri,
        'name': file.name,
      });
      if (path == null || path.isEmpty) {
        throw const FormatException('无法读取文件内容');
      }
      return path;
    } on PlatformException catch (e) {
      if (e.code == 'CANCELLED') {
        throw const ImportCancelledException();
      }
      throw Exception(e.message ?? '读取文件失败');
    }
  }

  static String extensionOf(String name) {
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  static bool isSupported(String name) =>
      supportedExtensions.contains(extensionOf(name));
}
