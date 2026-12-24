import 'dart:ui' show ColorFilter;

/// 漫画图片色彩增强：亮度 / 对比度 / 饱和度 / 灰度 / 反色。
///
/// 通过把多个 5x5 齐次矩阵依次复合为一个 4x5 颜色矩阵，
/// 仅在非默认参数时返回 [ColorFilter]，默认参数返回 null 以避免额外绘制开销。
class ComicImageFilter {
  ComicImageFilter._();

  static const double _lumaR = 0.2126;
  static const double _lumaG = 0.7152;
  static const double _lumaB = 0.0722;

  /// 判断参数是否均为默认值（无需应用滤镜）。
  static bool isDefault({
    required double brightness,
    required double contrast,
    required double saturation,
    required bool grayscale,
    required bool invert,
  }) {
    return brightness == 0 &&
        contrast == 1 &&
        saturation == 1 &&
        !grayscale &&
        !invert;
  }

  /// 构建颜色滤镜；全部为默认值时返回 null。
  ///
  /// 计算顺序：先饱和度（灰度等价于饱和度 0），再对比度 + 亮度，
  /// 最后反色（作用于调整后的输出）。
  static ColorFilter? build({
    required double brightness,
    required double contrast,
    required double saturation,
    required bool grayscale,
    required bool invert,
  }) {
    if (isDefault(
      brightness: brightness,
      contrast: contrast,
      saturation: saturation,
      grayscale: grayscale,
      invert: invert,
    )) {
      return null;
    }

    // 饱和度矩阵（Rec.709 亮度系数；灰度强制饱和度为 0）
    final s = grayscale ? 0.0 : saturation;
    final saturationMatrix = <double>[
      _lumaR + s * (1 - _lumaR),
      _lumaG * (1 - s),
      _lumaB * (1 - s),
      0,
      0,
      _lumaR * (1 - s),
      _lumaG + s * (1 - _lumaG),
      _lumaB * (1 - s),
      0,
      0,
      _lumaR * (1 - s),
      _lumaG * (1 - s),
      _lumaB + s * (1 - _lumaB),
      0,
      0,
      0,
      0,
      0,
      1,
      0,
      0,
      0,
      0,
      0,
      1,
    ];

    // 对比度 + 亮度：scale = contrast，offset = 255 * ((1-contrast)/2 + brightness)
    final offset = 255 * ((1 - contrast) * 0.5 + brightness);
    final contrastBrightnessMatrix = <double>[
      contrast,
      0,
      0,
      0,
      offset,
      0,
      contrast,
      0,
      0,
      offset,
      0,
      0,
      contrast,
      0,
      offset,
      0,
      0,
      0,
      1,
      0,
      0,
      0,
      0,
      0,
      1,
    ];

    var matrix = _multiply5(contrastBrightnessMatrix, saturationMatrix);

    // 反色最后应用：scale=-1, offset=255
    if (invert) {
      const invertMatrix = <double>[
        -1,
        0,
        0,
        0,
        255,
        0,
        -1,
        0,
        0,
        255,
        0,
        0,
        -1,
        0,
        255,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        0,
        1,
      ];
      matrix = _multiply5(invertMatrix, matrix);
    }

    // 5x5 齐次矩阵的最后一行为 [0,0,0,0,1]，ColorFilter.matrix 只取前 4x5
    return ColorFilter.matrix(matrix.sublist(0, 20));
  }

  /// 5x5 齐次矩阵乘法（行主序），返回结果矩阵。
  static List<double> _multiply5(List<double> a, List<double> b) {
    final result = List<double>.filled(25, 0);
    for (int row = 0; row < 5; row++) {
      for (int col = 0; col < 5; col++) {
        double sum = 0;
        for (int k = 0; k < 5; k++) {
          sum += a[row * 5 + k] * b[k * 5 + col];
        }
        result[row * 5 + col] = sum;
      }
    }
    return result;
  }
}
