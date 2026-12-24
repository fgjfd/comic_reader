import 'dart:convert';
import 'dart:typed_data';

import 'package:comic/core/sources/manwa_source.dart';
import 'package:encrypt/encrypt.dart';
import 'package:flutter_test/flutter_test.dart';

const String _testKey = '0B6666A0-BB59-1381-B746-a0E4C9AC';

Uint8List _buildWebpPayload() {
  // 最小 WebP 头部：RIFF + 长度 + WEBP + 负载
  return Uint8List.fromList([
    0x52, 0x49, 0x46, 0x46, // 'RIFF'
    0x1A, 0x00, 0x00, 0x00, // 文件长度占位
    0x57, 0x45, 0x42, 0x50, // 'WEBP'
    0x56, 0x50, 0x38, 0x20, // 'VP8 '
    0x0A, 0x00, 0x00, 0x00, // 块长度
    0x00, 0x00, 0x00, 0x00,
    0x9D, 0x01, 0x2A,
    0x10, 0x00, 0x10, 0x00,
  ]);
}

Uint8List _buildJpegPayload() {
  return Uint8List.fromList([
    0xFF, 0xD8, 0xFF, 0xE0, // SOI + APP0
    0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01,
    0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00,
    0xFF, 0xD9, // EOI
  ]);
}

Uint8List _encryptLikeManwa(Uint8List plaintext) {
  final ivBytes = Uint8List.fromList(
    List<int>.generate(16, (i) => (i * 7 + 3) & 0xFF),
  );
  final encrypter = Encrypter(
    AES(Key.fromUtf8(_testKey), mode: AESMode.cbc, padding: 'PKCS7'),
  );
  final encrypted = encrypter.encryptBytes(plaintext, iv: IV(ivBytes));
  return Uint8List.fromList([...ivBytes, ...encrypted.bytes]);
}

void main() {
  group('ManwaSource 元数据', () {
    test('源标识与图片请求头符合约定', () {
      final source = ManwaSource.instance;
      expect(source.id, 'manwa1');
      expect(source.name, '漫蛙1');
      expect(source.baseUrl, 'https://www.manwacx.cc/');
      expect(source.imageReferer, 'https://www.manwacx.cc/');
      final headers = source.imageHeaders;
      expect(headers['Referer'], 'https://www.manwacx.cc/');
      expect(headers['User-Agent'], contains('Mozilla/5.0'));
    });
  });

  group('ManwaSource.decryptImageBytes', () {
    test('明文 JPEG/WebP/PNG/GIF 直接透传', () {
      final jpeg = _buildJpegPayload();
      final webp = _buildWebpPayload();
      final png = Uint8List.fromList([
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        0x00,
        0x00,
        0x00,
        0x0D,
        0x49,
        0x48,
        0x44,
        0x52,
      ]);
      final gif = Uint8List.fromList([
        0x47,
        0x49,
        0x46,
        0x38,
        0x39,
        0x61,
        0x01,
        0x00,
        0x01,
        0x00,
        0x00,
        0x00,
        0x00,
      ]);

      expect(ManwaSource.decryptImageBytes(jpeg), equals(jpeg));
      expect(ManwaSource.decryptImageBytes(webp), equals(webp));
      expect(ManwaSource.decryptImageBytes(png), equals(png));
      expect(ManwaSource.decryptImageBytes(gif), equals(gif));
    });

    test('AES-CBC/PKCS7 加密的 WebP 可还原为原始字节', () {
      final plaintext = _buildWebpPayload();
      final encrypted = _encryptLikeManwa(plaintext);
      expect(encrypted.take(4).toList(), isNot([0x52, 0x49, 0x46, 0x46]));

      final decrypted = ManwaSource.decryptImageBytes(encrypted);
      expect(decrypted, equals(plaintext));
      expect(decrypted.take(4).toList(), [0x52, 0x49, 0x46, 0x46]);
    });

    test('AES-CBC/PKCS7 加密的 JPEG 可还原为原始字节', () {
      final plaintext = _buildJpegPayload();
      final encrypted = _encryptLikeManwa(plaintext);

      final decrypted = ManwaSource.decryptImageBytes(encrypted);
      expect(decrypted, equals(plaintext));
      expect(decrypted.take(3).toList(), [0xFF, 0xD8, 0xFF]);
    });

    test('密钥长度校验：当前密钥 UTF-8 字节数应为 32', () {
      expect(utf8.encode(_testKey).length, 32);
    });

    test('空数据 / 过短密文 / 非块对齐密文抛出异常', () {
      expect(
        () => ManwaSource.decryptImageBytes(Uint8List(0)),
        throwsA(isA<ManwaSourceException>()),
      );
      expect(
        () => ManwaSource.decryptImageBytes(Uint8List(20)),
        throwsA(isA<ManwaSourceException>()),
      );
      // IV(16) + 17 字节密文，非 AES 块对齐
      expect(
        () => ManwaSource.decryptImageBytes(Uint8List(33)),
        throwsA(isA<ManwaSourceException>()),
      );
    });

    test('解密结果不是有效图片时抛出异常', () {
      final notImage = Uint8List.fromList(utf8.encode('not-an-image-payload'));
      final encrypted = _encryptLikeManwa(notImage);
      expect(
        () => ManwaSource.decryptImageBytes(encrypted),
        throwsA(isA<ManwaSourceException>()),
      );
    });
  });
}
