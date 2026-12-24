import 'baozi_source.dart';
import 'caigle_source.dart';
import 'comic_source.dart';
import 'favcomic_source.dart';
import 'manwa_source.dart';
import 'tencent_source.dart';
import 'wmh_source.dart';

/// 已接入的在线漫画源列表（新增源后在此注册，首页/搜索页会自动展示切换项）。
class SourceRegistry {
  SourceRegistry._();

  static final List<ComicSource> all = <ComicSource>[
    ...ManwaSource.allInstances,
    BaoziSource.instance,
    CaigleSource.instance,
    WmhSource.instance,
    FavcomicSource.instance,
    TencentSource.instance,
  ];
}
