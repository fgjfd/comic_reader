import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

/// 漫画源通用异常（可直接展示给用户的中文文案）。
class SourceException implements Exception {
  final String message;
  const SourceException(this.message);

  @override
  String toString() => message;
}

/// 各站点适配器共享的 HTML / URL / 文本 / AES 工具。
class SourceUtils {
  SourceUtils._();

  static Document parseHtml(String html) => html_parser.parse(html);

  static bool hasClassContaining(Element e, String token) =>
      e.classes.any((c) => c.contains(token));

  /// HTML 中 class 包含 [token] 的所有元素。
  static Iterable<Element> elementsByClassContaining(
    Document doc,
    String token,
  ) => doc.querySelectorAll('[class]').where((e) => hasClassContaining(e, token));

  static String normalizeSpace(String? value) =>
      (value ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

  /// 返回元素第一个非空属性值。
  static String? firstAttr(Element? element, List<String> names) {
    if (element == null) return null;
    for (final name in names) {
      final value = element.attributes[name]?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  /// 以 [base] 解析相对链接，仅允许 http/https。
  static String? absoluteUrl(String base, String? raw) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) return null;
    try {
      final uri = Uri.parse(base).resolve(value);
      if (uri.scheme != 'http' && uri.scheme != 'https') return null;
      return uri.toString();
    } catch (_) {
      return null;
    }
  }

  static bool isHttpUrl(String? url) {
    if (url == null) return false;
    return url.startsWith('http://') || url.startsWith('https://');
  }

  /// 解析标签：支持 `["a","b"]` 或 `"a,b,c"`。
  static List<String> parseTags(dynamic raw) {
    final result = <String>[];
    if (raw is List) {
      for (final item in raw) {
        final t = normalizeSpace(item?.toString());
        if (t.isNotEmpty && !result.contains(t)) result.add(t);
      }
    } else if (raw is String) {
      for (final part in raw.split(RegExp(r'[,，、]'))) {
        final t = normalizeSpace(part);
        if (t.isNotEmpty && !result.contains(t)) result.add(t);
      }
    }
    return result;
  }

  static bool hasImageMagic(Uint8List b) {
    if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
      return true;
    }
    if (b.length >= 8 &&
        b[0] == 0x89 &&
        b[1] == 0x50 &&
        b[2] == 0x4E &&
        b[3] == 0x47) {
      return true;
    }
    if (b.length >= 6 &&
        b[0] == 0x47 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x38) {
      return true;
    }
    if (b.length >= 12 &&
        b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50) {
      return true;
    }
    return false;
  }

  /// AES-CBC/PKCS7 解密：数据前 [ivLength] 字节为 IV，其余为密文。
  static Uint8List aesCbcDecrypt(
    Uint8List key,
    Uint8List data, {
    int ivLength = 16,
  }) {
    if (key.length != 16 && key.length != 24 && key.length != 32) {
      throw SourceException('AES 密钥长度无效（${key.length} 字节）');
    }
    if (data.length <= ivLength || (data.length - ivLength) % 16 != 0) {
      throw const SourceException('加密数据长度无效');
    }
    try {
      final iv = enc.IV(Uint8List.fromList(data.sublist(0, ivLength)));
      final cipherText = enc.Encrypted(
        Uint8List.fromList(data.sublist(ivLength)),
      );
      final encrypter = enc.Encrypter(
        enc.AES(enc.Key(key), mode: enc.AESMode.cbc, padding: 'PKCS7'),
      );
      return Uint8List.fromList(encrypter.decryptBytes(cipherText, iv: iv));
    } catch (e) {
      throw SourceException('解密失败：$e');
    }
  }

  /// Base64 解码（忽略非法字符，便于适配非标准 Base64 数据）。
  static Uint8List decodeBase64Loose(String text, {bool urlsafe = false}) {
    var cleaned = text.replaceAll(RegExp(r'\s+'), '');
    if (!urlsafe) {
      cleaned = cleaned.replaceAll(RegExp(r'[^A-Za-z0-9+/=]'), '');
      cleaned = cleaned.replaceAll('-', '+').replaceAll('_', '/');
    } else {
      cleaned = cleaned.replaceAll(RegExp(r'[^A-Za-z0-9\-_=]'), '');
      cleaned = cleaned.replaceAll('-', '+').replaceAll('_', '/');
    }
    final pad = (4 - cleaned.length % 4) % 4;
    cleaned = cleaned + '=' * pad;
    return Uint8List.fromList(const Base64Decoder().convert(cleaned));
  }
}
