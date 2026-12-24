import 'package:flutter/material.dart';
import '../../core/models/comic_model.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/group_manager.dart';
import '../../core/themes/theme_controller.dart';

/// 公共「添加漫画」弹窗
///
/// 列出全部已导入的书，勾选加入指定分组（一本可进多个分组）。
/// 已在该分组内的书默认选中，可取消（取消=移出）。
/// 分组页与书架模式共用。
Future<void> showAddComicsSheet(BuildContext context, CustomGroup group) async {
  final cm = ComicManager();
  final tc = ThemeController();
  final c = tc.colors;
  final all = List<Comic>.from(cm.comics);
  final inGroup = Set<String>.from(group.comicNames);

  // 已加入的书默认选中
  final selected = Set<String>.from(inGroup);

  await showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.only(
        topLeft: Radius.circular(12),
        topRight: Radius.circular(12),
      ),
    ),
    builder: (context) {
      return StatefulBuilder(
        builder: (context, setSheetState) {
          return Container(
            height: MediaQuery.of(context).size.height * 0.75,
            decoration: BoxDecoration(
              color: c.cardBackground,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(12),
                topRight: Radius.circular(12),
              ),
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    '添加漫画',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: c.primaryText,
                    ),
                  ),
                ),
                Expanded(
                  child: all.isEmpty
                      ? Center(
                          child: Text(
                            '还没有导入任何书',
                            style: TextStyle(
                              fontSize: 14,
                              color: c.secondaryText,
                            ),
                          ),
                        )
                      : ListView.builder(
                          itemCount: all.length,
                          itemBuilder: (context, index) {
                            final comic = all[index];
                            final isSelected = selected.contains(comic.name);
                            return InkWell(
                              onTap: () {
                                setSheetState(() {
                                  if (isSelected) {
                                    selected.remove(comic.name);
                                  } else {
                                    selected.add(comic.name);
                                  }
                                });
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      isSelected
                                          ? Icons.check_circle
                                          : Icons.circle_outlined,
                                      size: 22,
                                      color: isSelected
                                          ? c.accent
                                          : c.secondaryText,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        comic.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 14,
                                          color: c.primaryText,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
                // 底部操作
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: c.divider)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          onPressed: () {
                            setSheetState(() {
                              if (selected.length == all.length &&
                                  all.isNotEmpty) {
                                // 已全选 → 回到只选已加入的书
                                selected
                                  ..clear()
                                  ..addAll(inGroup);
                              } else {
                                // 全选全部书
                                selected
                                  ..clear()
                                  ..addAll(all.map((e) => e.name));
                              }
                            });
                          },
                          child: Text(
                            selected.length == all.length && all.isNotEmpty
                                ? '取消全选'
                                : '全选',
                            style: TextStyle(color: c.accent, fontSize: 14),
                          ),
                        ),
                      ),
                      Text(
                        '已选 ${selected.length}',
                        style: TextStyle(fontSize: 14, color: c.secondaryText),
                      ),
                      Expanded(
                        child: FilledButton(
                          onPressed: () async {
                            await cm.groupManager.addComicsToGroup(
                              group.id,
                              selected.toList(),
                            );
                            if (!context.mounted) return;
                            Navigator.pop(context);
                            // 同步内存中的分组对象，并触发调用方刷新
                            group.comicNames
                              ..clear()
                              ..addAll(selected);
                          },
                          style: FilledButton.styleFrom(
                            backgroundColor: c.accent,
                          ),
                          child: const Text('保存'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );
}
