import 'dart:typed_data';

/// 在线漫画源统一数据模型与接口。
///
/// 所有在线源只读取公开的搜索/详情/章节/图片接口，不绕过任何登录或付费限制。

/// 搜索结果 / 列表使用的漫画摘要
class SourceComicSummary {
  final String id;
  final String title;
  final String author;
  final String coverUrl;
  final String description;
  final List<String> tags;

  const SourceComicSummary({
    required this.id,
    required this.title,
    this.author = '',
    this.coverUrl = '',
    this.description = '',
    this.tags = const [],
  });
}

/// 源站章节信息
class SourceChapter {
  final String id;
  final String title;
  final int index;
  final bool locked;
  final int imageCount;

  const SourceChapter({
    required this.id,
    required this.title,
    required this.index,
    this.locked = false,
    this.imageCount = 0,
  });
}

/// 源站漫画详情（元数据 + 章节列表）
class SourceComicDetail {
  final String id;
  final String title;
  final String author;
  final String coverUrl;
  final String description;
  final List<String> tags;
  final List<SourceChapter> chapters;

  const SourceComicDetail({
    required this.id,
    required this.title,
    this.author = '',
    this.coverUrl = '',
    this.description = '',
    this.tags = const [],
    this.chapters = const [],
  });
}

/// 源站分类项（用于在线源按分类浏览）
class SourceCategory {
  final String id;
  final String name;

  const SourceCategory({required this.id, required this.name});
}

/// 章节内单张图片引用
class SourceImage {
  final String url;
  final int width;
  final int height;

  const SourceImage({required this.url, this.width = 0, this.height = 0});
}

/// 在线漫画源抽象接口
abstract class ComicSource {
  /// 源唯一标识（用于持久化/去重）
  String get id;

  /// 源显示名称
  String get name;

  /// 源站点根地址（以 `/` 结尾）
  String get baseUrl;

  /// 图片/CDN 请求使用的 Referer
  String get imageReferer;

  /// 图片/CDN 请求头
  Map<String, String> get imageHeaders;

  /// 站内分类（无分类的源返回空列表）
  List<SourceCategory> get categories => const [];

  /// 搜索漫画
  Future<List<SourceComicSummary>> search(String keyword);

  /// 按分类浏览（page 从 1 开始）
  Future<List<SourceComicSummary>> fetchCategory(
    String categoryId, {
    int page = 1,
  }) async => const [];

  /// 首页推荐（无推荐的源返回空列表）
  Future<List<SourceComicSummary>> fetchRecommendations() async => const [];

  /// 轻量测速（毫秒；不可用/失败返回 null）
  Future<int?> measureLatency() async => null;

  /// 获取漫画详情（含章节列表）
  Future<SourceComicDetail> getDetail(String comicId);

  /// 获取章节图片列表（按页顺序）
  Future<List<SourceImage>> getChapterImages(String chapterId);

  /// 下载并返回最终明文图片字节（负责必要的解密）
  Future<Uint8List> fetchImageBytes(String url);
}
