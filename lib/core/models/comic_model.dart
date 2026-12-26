/// 漫画数据模型
class Comic {
  /// 漫画名
  final String name;

  /// 章节列表（当前）
  final List<Chapter> chapters;

  /// 导入时的原始章节数量（用于在书架展示时保持不变）
  final int originalChapterCount;

  /// 封面图片路径
  final String? coverImagePath;

  /// 内容类型：'comic' = 漫画（图片章节），'epub' = 电子书（文本章节）
  final String type;

  /// 在线下载来源信息（仅下载生成的漫画有值；本地导入/电子书为 null）
  final String? sourceId;
  final String? sourceComicId;
  final String? sourceName;

  /// 构造函数
  Comic(
    this.name,
    this.chapters, {
    int? originalChapterCount,
    this.coverImagePath,
    this.type = 'comic',
    this.sourceId,
    this.sourceComicId,
    this.sourceName,
  }) : originalChapterCount = originalChapterCount ?? chapters.length;

  /// 是否为电子书（含 TXT 纯文本，复用同一套阅读/书签/进度能力）
  bool get isEpub => type == 'epub' || type == 'txt';

  /// 是否为 TXT 纯文本书（用于书架显示 TXT 徽标）
  bool get isTxt => type == 'txt';

  /// 是否为 PDF 漫画
  bool get isPdf => type == 'pdf';

  /// 从 JSON 映射创建 Comic 对象
  factory Comic.fromJson(Map<String, dynamic> json) {
    // 章节数据兼容：缺失或类型不符时降级为空列表，避免整本书解析失败丢失
    final rawChapters = json['chapters'];
    final chapters = rawChapters is List
        ? rawChapters
              .whereType<Map<String, dynamic>>()
              .map((c) => Chapter.fromJson(c))
              .toList()
        : <Chapter>[];
    return Comic(
      json['name'] ?? '',
      chapters,
      originalChapterCount: json['originalChapterCount'] ?? chapters.length,
      coverImagePath: json['coverImagePath'],
      type: json['type'] ?? 'comic',
      sourceId: json['sourceId']?.toString(),
      sourceComicId: json['sourceComicId']?.toString(),
      sourceName: json['sourceName']?.toString(),
    );
  }

  /// 将 Comic 对象转换为 JSON 映射
  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'chapters': chapters.map((chapter) => chapter.toJson()).toList(),
      'originalChapterCount': originalChapterCount,
      'coverImagePath': coverImagePath,
      'type': type,
      if (sourceId != null) 'sourceId': sourceId,
      if (sourceComicId != null) 'sourceComicId': sourceComicId,
      if (sourceName != null) 'sourceName': sourceName,
    };
  }
}

/// 图片数据模型
class ComicImage {
  /// 图片路径
  final String path;

  /// 图片原始宽度
  final int originalWidth;

  /// 图片原始高度
  final int originalHeight;

  /// 在章节中的位置（第几张）
  final int positionInChapter;

  /// 构造函数
  ComicImage(
    this.path,
    this.originalWidth,
    this.originalHeight,
    this.positionInChapter,
  );

  /// 根据屏幕宽度计算显示高度
  double getDisplayHeight(double screenWidth) {
    if (originalWidth <= 0 || originalHeight <= 0) {
      return screenWidth * 1.5;
    }
    double aspectRatio = originalWidth / originalHeight;
    return screenWidth / aspectRatio;
  }

  /// 从 JSON 映射创建 ComicImage 对象
  factory ComicImage.fromJson(Map<String, dynamic> json) {
    return ComicImage(
      json['path'],
      json['originalWidth'] ?? json['height']?.toInt() ?? 1920,
      json['originalHeight'] ?? 1080,
      json['positionInChapter'],
    );
  }

  /// 将 ComicImage 对象转换为 JSON 映射
  Map<String, dynamic> toJson() {
    return {
      'path': path,
      'originalWidth': originalWidth,
      'originalHeight': originalHeight,
      'positionInChapter': positionInChapter,
    };
  }
}

/// 章节数据模型
class Chapter {
  /// 章节号
  final int number;

  /// 章节路径
  final String path;

  /// 章节中的图片列表（电子书章节为空）
  final List<ComicImage> images;

  /// 章节标题（电子书从 NCX/HTML 提取，漫画可为空）
  final String? title;

  /// 在线下载章节 ID（用于增量合并/覆盖同章节；本地导入为 null）
  final String? sourceChapterId;

  /// 构造函数
  Chapter(
    this.number,
    this.path,
    this.images, {
    this.title,
    this.sourceChapterId,
  });

  /// 从 JSON 映射创建 Chapter 对象
  factory Chapter.fromJson(Map<String, dynamic> json) {
    return Chapter(
      json['number'],
      json['path'],
      (json['images'] as List)
          .map((imgJson) => ComicImage.fromJson(imgJson))
          .toList(),
      title: json['title'],
      sourceChapterId: json['sourceChapterId']?.toString(),
    );
  }

  /// 将 Chapter 对象转换为 JSON 映射
  Map<String, dynamic> toJson() {
    return {
      'number': number,
      'path': path,
      'images': images.map((img) => img.toJson()).toList(),
      'title': title,
      if (sourceChapterId != null) 'sourceChapterId': sourceChapterId,
    };
  }
}
