import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

/// 通过解析图片文件头快速获取原始尺寸（宽/高）。
///
/// 与解码整张图片不同，这里只读取文件头部若干 KB 的字节即可得到尺寸，
/// 开销在毫秒级以内，适合在渲染前为大量漫画页预先确定高度，
/// 避免列表项高度在图片加载前后突变导致的滚动跳动。
/// 支持 PNG / JPEG / WebP。
class ImageDimensionReader {
  /// 按路径缓存：本地漫画文件导入后不会变化，无需重复读取
  static final Map<String, Size> _cache = {};

  /// 读取指定图片文件的原始尺寸，失败时返回 null
  static Future<Size?> read(String path) async {
    final cached = _cache[path];
    if (cached != null) return cached;

    RandomAccessFile? raf;
    try {
      raf = await File(path).open();
      // 尺寸信息几乎都在文件前 64KB 内（极少数 JPEG 的 SOF 标记会更靠后）
      final head = await raf.read(65536);
      Size? size = _parse(head);
      if (size == null) {
        final fileLength = await raf.length();
        if (fileLength > head.length) {
          final rest = await raf.read(fileLength - head.length);
          size = _parse(
            (BytesBuilder(copy: false)
                  ..add(head)
                  ..add(rest))
                .toBytes(),
          );
        }
      }
      if (size != null) {
        _cache[path] = size;
      }
      return size;
    } catch (_) {
      return null;
    } finally {
      await raf?.close();
    }
  }

  static Size? _parse(Uint8List bytes) {
    if (bytes.length < 24) return null;

    // PNG: 签名 89 50 4E 47，IHDR 中固定偏移处即为宽高
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      final bd = ByteData.sublistView(bytes);
      return _valid(bd.getUint32(16), bd.getUint32(20));
    }

    // JPEG: FFD8 起始，扫描段标记找 SOF
    if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
      return _parseJpeg(bytes);
    }

    // WebP: RIFF????WEBP
    if (bytes.length >= 16 &&
        bytes[8] == 0x57 && // 'W'
        bytes[9] == 0x45 && // 'E'
        bytes[10] == 0x42 && // 'B'
        bytes[11] == 0x50) {
      // 'P'
      return _parseWebp(bytes);
    }

    return null;
  }

  static Size? _parseJpeg(Uint8List bytes) {
    final bd = ByteData.sublistView(bytes);
    int i = 2;
    while (i + 9 < bytes.length) {
      if (bytes[i] != 0xFF) {
        i++;
        continue;
      }
      final marker = bytes[i + 1];
      // 无负载的标记，直接跳过
      if (marker == 0xD8 ||
          marker == 0x01 ||
          (marker >= 0xD0 && marker <= 0xD7)) {
        i += 2;
        continue;
      }
      // EOI / SOS：头部结束仍未找到 SOF
      if (marker == 0xD9 || marker == 0xDA) return null;
      // SOF0~SOF15（排除 DHT/JPG/DAC），其后紧跟 精度、高、宽
      if (marker >= 0xC0 &&
          marker <= 0xCF &&
          marker != 0xC4 &&
          marker != 0xC8 &&
          marker != 0xCC) {
        return _valid(bd.getUint16(i + 7), bd.getUint16(i + 5));
      }
      final segmentLength = bd.getUint16(i + 2);
      i += 2 + segmentLength;
    }
    return null;
  }

  static Size? _parseWebp(Uint8List bytes) {
    if (bytes.length < 30) return null;
    final type = String.fromCharCodes(bytes.sublist(12, 16));
    final bd = ByteData.sublistView(bytes);

    if (type == 'VP8 ') {
      // 有损：帧起始码后为 14 位宽、14 位高（小端）
      final width = bd.getUint16(26, Endian.little) & 0x3FFF;
      final height = bd.getUint16(28, Endian.little) & 0x3FFF;
      return _valid(width, height);
    }
    if (type == 'VP8L') {
      // 无损：0x2F 签名后 4 字节按位打包了宽-1、高-1
      final bits = bd.getUint32(21, Endian.little);
      final width = (bits & 0x3FFF) + 1;
      final height = ((bits >> 14) & 0x3FFF) + 1;
      return _valid(width, height);
    }
    if (type == 'VP8X') {
      // 扩展：24 位小端的画布宽-1、高-1
      final width = (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16)) + 1;
      final height = (bytes[27] | (bytes[28] << 8) | (bytes[29] << 16)) + 1;
      return _valid(width, height);
    }
    return null;
  }

  static Size? _valid(int width, int height) {
    if (width <= 0 || height <= 0) return null;
    return Size(width.toDouble(), height.toDouble());
  }
}
