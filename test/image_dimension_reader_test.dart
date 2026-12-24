import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/utils/image_dimension_reader.dart';

/// 构造最小合法 PNG（签名 + IHDR，解析器不校验 CRC）
Uint8List buildPng(int width, int height) {
  final bytes = Uint8List(33);
  final bd = ByteData.sublistView(bytes);
  bytes.setRange(0, 8, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  bd.setUint32(8, 13); // IHDR 数据长度
  bytes.setRange(12, 16, [0x49, 0x48, 0x44, 0x52]); // 'IHDR'
  bd.setUint32(16, width);
  bd.setUint32(20, height);
  return bytes;
}

/// 构造最小合法 JPEG：SOI + APP0 段 + SOF0 + EOI
Uint8List buildJpeg(int width, int height) {
  final builder = BytesBuilder();
  builder.add([0xFF, 0xD8]);
  // APP0：用于验证段跳过逻辑（长度 4，含长度自身 2 字节）
  builder.add([0xFF, 0xE0, 0x00, 0x04, 0xAA, 0xBB]);
  // SOF0：长度 17，精度 8 位，随后为高、宽
  builder.add([0xFF, 0xC0, 0x00, 0x11, 0x08]);
  final sof = ByteData(4);
  sof.setUint16(0, height);
  sof.setUint16(2, width);
  builder.add(sof.buffer.asUint8List());
  // 其余 SOF 负载（分量信息）
  builder.add([0x03, 0x01, 0x22, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01]);
  builder.add([0xFF, 0xD9]);
  return builder.toBytes();
}

/// 构造最小合法 WebP（VP8X 扩展格式）
Uint8List buildWebp(int width, int height) {
  final bytes = Uint8List(30);
  final bd = ByteData.sublistView(bytes);
  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  bd.setUint32(4, 22, Endian.little);
  bytes.setRange(8, 12, 'WEBP'.codeUnits);
  bytes.setRange(12, 16, 'VP8X'.codeUnits);
  bd.setUint32(16, 10, Endian.little);
  final w = width - 1;
  final h = height - 1;
  bytes[24] = w & 0xFF;
  bytes[25] = (w >> 8) & 0xFF;
  bytes[26] = (w >> 16) & 0xFF;
  bytes[27] = h & 0xFF;
  bytes[28] = (h >> 8) & 0xFF;
  bytes[29] = (h >> 16) & 0xFF;
  return bytes;
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dimension_reader_test');
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  Future<String> writeFile(String name, List<int> bytes) async {
    final file = File('${tempDir.path}/$name');
    await file.writeAsBytes(bytes);
    return file.path;
  }

  test('PNG 文件头解析', () async {
    final path = await writeFile('a.png', buildPng(1200, 1800));
    final size = await ImageDimensionReader.read(path);
    expect(size?.width, 1200);
    expect(size?.height, 1800);
  });

  test('JPEG 文件头解析（可跳过 APP 段）', () async {
    final path = await writeFile('b.jpg', buildJpeg(900, 2400));
    final size = await ImageDimensionReader.read(path);
    expect(size?.width, 900);
    expect(size?.height, 2400);
  });

  test('WebP 文件头解析', () async {
    final path = await writeFile('c.webp', buildWebp(1600, 2000));
    final size = await ImageDimensionReader.read(path);
    expect(size?.width, 1600);
    expect(size?.height, 2000);
  });

  test('非图片文件返回 null', () async {
    final path = await writeFile(
      'd.txt',
      'hello world, this is not an image'.codeUnits,
    );
    final size = await ImageDimensionReader.read(path);
    expect(size, isNull);
  });

  test('文件不存在返回 null', () async {
    final size = await ImageDimensionReader.read(
      '${tempDir.path}/not_exist.png',
    );
    expect(size, isNull);
  });
}
