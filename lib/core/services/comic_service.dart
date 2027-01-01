import 'dart:io';
import 'package:flutter/foundation.dart';
import 'dart:convert';
import 'package:path_provider/path_provider.dart';
import '../models/comic_model.dart';

class ComicService {
  static Future<List<Comic>> loadComics() async {
    try {
      Directory appDocDir = await getApplicationDocumentsDirectory();
      String comicsPath = '${appDocDir.path}/comics.json';
      File comicsFile = File(comicsPath);

      if (await comicsFile.exists()) {
        String comicsJson = await comicsFile.readAsString();
        List<dynamic> comicsData = json.decode(comicsJson);
        List<Comic> comics = comicsData
            .map((comicJson) => Comic.fromJson(comicJson))
            .toList();

        List<Comic> validComics = [];
        for (Comic comic in comics) {
          bool hasValidFiles = false;

          if (comic.coverImagePath != null &&
              comic.coverImagePath!.isNotEmpty) {
            File coverFile = File(comic.coverImagePath!);
            if (coverFile.existsSync()) {
              hasValidFiles = true;
            }
          }

          if (!hasValidFiles &&
              comic.chapters.isNotEmpty &&
              comic.chapters[0].images.isNotEmpty) {
            File firstImageFile = File(comic.chapters[0].images[0].path);
            if (firstImageFile.existsSync()) {
              hasValidFiles = true;
            }
          }

          // PDF/TXT/EPUB 等单文件型漫画：images 为空，但 chapter.path 指向文件。
          // 加密 PDF 封面可能提取失败（coverImagePath 为 null），但章节文件在 → 仍有效。
          if (!hasValidFiles &&
              comic.chapters.isNotEmpty &&
              comic.chapters[0].path.isNotEmpty) {
            final chapterFile = File(comic.chapters[0].path);
            if (chapterFile.existsSync()) {
              hasValidFiles = true;
            }
          }

          if (hasValidFiles) {
            validComics.add(comic);
          } else {
            debugPrint('漫画文件不存在，删除: ${comic.name}');
          }
        }

        if (validComics.length != comics.length) {
          await saveComics(validComics);
        }

        return validComics;
      } else {
        return [];
      }
    } catch (e) {
      return [];
    }
  }

  /// 原子写入：先写临时文件再替换，防止写入中断导致 JSON 损坏（历史记录全丢）
  static Future<void> _atomicWrite(File target, String content) async {
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(content);
    if (await target.exists()) {
      await target.delete();
    }
    await tmp.rename(target.path);
  }

  static Future<void> saveComics(List<Comic> comics) async {
    try {
      Directory appDocDir = await getApplicationDocumentsDirectory();
      String comicsPath = '${appDocDir.path}/comics.json';
      File comicsFile = File(comicsPath);

      String comicsJson = json.encode(
        comics.map((comic) => comic.toJson()).toList(),
      );
      await ComicService._atomicWrite(comicsFile, comicsJson);
    } catch (e) {}
  }

  static Future<void> deleteComic(List<Comic> comics, int index) async {
    Comic removed = comics.removeAt(index);

    try {
      Directory appDocDir = await getApplicationDocumentsDirectory();
      String progressPath = '${appDocDir.path}/reading_progress.json';
      File progressFile = File(progressPath);

      if (await progressFile.exists()) {
        String progressJson = await progressFile.readAsString();
        Map<String, dynamic> progress = json.decode(progressJson);
        if (progress.containsKey(removed.name)) {
          progress.remove(removed.name);
          String newProgressJson = json.encode(progress);
          await ComicService._atomicWrite(progressFile, newProgressJson);
        }
      }
    } catch (e) {}
  }

  static Future<Comic> deleteChapter(
    List<Comic> comics,
    int comicIndex,
    int chapterIndex,
  ) async {
    Comic comic = comics[comicIndex];
    List<Chapter> newChapters = List.from(comic.chapters);
    newChapters.removeAt(chapterIndex);
    // 必须保留 type / coverImagePath 等业务字段，否则删章节后书会变成图集
    Comic newComic = Comic(
      comic.name,
      newChapters,
      originalChapterCount: comic.originalChapterCount,
      type: comic.type,
      coverImagePath: comic.coverImagePath,
      sourceId: comic.sourceId,
      sourceComicId: comic.sourceComicId,
      sourceName: comic.sourceName,
    );
    comics[comicIndex] = newComic;

    try {
      Directory appDocDir = await getApplicationDocumentsDirectory();
      String progressPath = '${appDocDir.path}/reading_progress.json';
      File progressFile = File(progressPath);

      if (await progressFile.exists()) {
        String progressJson = await progressFile.readAsString();
        Map<String, dynamic> progress = json.decode(progressJson);

        if (progress.containsKey(comic.name)) {
          Map<String, dynamic> comicProgress = Map<String, dynamic>.from(
            progress[comic.name],
          );
          int savedChapterNumber = comicProgress['chapter'];
          int savedImage = comicProgress['image'];

          if (newChapters.isEmpty) {
            progress.remove(comic.name);
          } else {
            int removedChapterNumber = comic.chapters[chapterIndex].number;
            if (savedChapterNumber == removedChapterNumber) {
              if (chapterIndex < newChapters.length) {
                int newChapIdx = chapterIndex;
                int newImg = savedImage;
                if (newImg >= newChapters[newChapIdx].images.length) {
                  newImg = newChapters[newChapIdx].images.length - 1;
                }
                progress[comic.name] = {
                  'chapter': newChapters[newChapIdx].number,
                  'image': newImg,
                };
              } else if (chapterIndex - 1 >= 0) {
                int newChapIdx = chapterIndex - 1;
                int newImg = savedImage;
                if (newImg >= newChapters[newChapIdx].images.length) {
                  newImg = newChapters[newChapIdx].images.length - 1;
                }
                progress[comic.name] = {
                  'chapter': newChapters[newChapIdx].number,
                  'image': newImg,
                };
              } else {
                progress.remove(comic.name);
              }
            } else {}
          }
        }

        String newProgressJson = json.encode(progress);
        await ComicService._atomicWrite(progressFile, newProgressJson);
      }
    } catch (e) {}

    return newComic;
  }

  static Future<void> saveReadingProgress(
    String comicName,
    int chapterNumber,
    int imageIndex, {
    double imageOffset = 0.0,
    int? pageIndex,
  }) async {
    try {
      Directory appDocDir = await getApplicationDocumentsDirectory();
      String progressPath = '${appDocDir.path}/reading_progress.json';
      File progressFile = File(progressPath);

      Map<String, dynamic> progress = {};
      if (await progressFile.exists()) {
        String progressJson = await progressFile.readAsString();
        progress = json.decode(progressJson);
      }

      // 保留已有 status（手动标记的阅读完毕/阅读中不被自动保存覆盖）
      String? existingStatus;
      final existing = progress[comicName];
      if (existing is Map && existing['status'] != null) {
        existingStatus = existing['status'].toString();
      }

      progress[comicName] = {
        'chapter': chapterNumber,
        'image': imageIndex,
        'imageOffset': imageOffset.clamp(0.0, 1.0),
        if (pageIndex != null) 'pageIndex': pageIndex,
        'lastReadAt': DateTime.now().toIso8601String(),
        if (existingStatus != null) 'status': existingStatus,
      };

      String progressJson = json.encode(progress);
      await ComicService._atomicWrite(progressFile, progressJson);
    } catch (e) {}
  }

  /// 手动设置阅读状态：'finished' = 阅读完毕，'reading' = 阅读中
  ///
  /// 只更新 status 字段，保留已有的进度位置与阅读时间。
  static Future<void> saveReadingStatus(String comicName, String status) async {
    try {
      Directory appDocDir = await getApplicationDocumentsDirectory();
      String progressPath = '${appDocDir.path}/reading_progress.json';
      File progressFile = File(progressPath);

      Map<String, dynamic> progress = {};
      if (await progressFile.exists()) {
        String progressJson = await progressFile.readAsString();
        progress = json.decode(progressJson);
      }

      final entry = progress[comicName];
      if (entry is Map) {
        progress[comicName] = {
          ...Map<String, dynamic>.from(entry),
          'status': status,
        };
      } else {
        // 无进度记录时也允许打标记（如从未读就标阅读完毕）
        progress[comicName] = {'chapter': 1, 'image': 0, 'status': status};
      }

      await ComicService._atomicWrite(progressFile, json.encode(progress));
    } catch (e) {}
  }

  static Future<Map<String, dynamic>?> loadReadingProgress(
    String comicName,
  ) async {
    try {
      Directory appDocDir = await getApplicationDocumentsDirectory();
      String progressPath = '${appDocDir.path}/reading_progress.json';
      File progressFile = File(progressPath);

      if (await progressFile.exists()) {
        String progressJson = await progressFile.readAsString();
        Map<String, dynamic> progress = json.decode(progressJson);
        if (progress.containsKey(comicName)) {
          Map<String, dynamic> comicProgress = progress[comicName];
          return {
            'chapter': comicProgress['chapter'],
            'image': comicProgress['image'],
            'imageOffset':
                ((comicProgress['imageOffset'] as num?)?.toDouble() ?? 0.0)
                    .clamp(0.0, 1.0)
                    .toDouble(),
            'pageIndex': comicProgress['pageIndex'] is num
                ? (comicProgress['pageIndex'] as num).toInt()
                : null,
          };
        }
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// 阅读进度条目（含最近阅读时间）
  static Future<List<ReadingProgressEntry>> loadAllReadingProgress() async {
    try {
      Directory appDocDir = await getApplicationDocumentsDirectory();
      String progressPath = '${appDocDir.path}/reading_progress.json';
      File progressFile = File(progressPath);

      if (!await progressFile.exists()) return [];

      String progressJson = await progressFile.readAsString();
      Map<String, dynamic> progress = json.decode(progressJson);
      List<ReadingProgressEntry> entries = [];
      progress.forEach((comicName, value) {
        Map<String, dynamic> comicProgress = value;
        entries.add(
          ReadingProgressEntry(
            comicName: comicName,
            chapter: comicProgress['chapter'],
            image: comicProgress['image'],
            lastReadAt: comicProgress['lastReadAt'] != null
                ? DateTime.tryParse(comicProgress['lastReadAt'].toString())
                : null,
            status: comicProgress['status']?.toString(),
          ),
        );
      });
      return entries;
    } catch (e) {
      return [];
    }
  }

  /// 读取某本书的手动阅读状态（'finished' / 'reading' / null = 自动判定）
  static Future<String?> loadReadingStatus(String comicName) async {
    try {
      Directory appDocDir = await getApplicationDocumentsDirectory();
      String progressPath = '${appDocDir.path}/reading_progress.json';
      File progressFile = File(progressPath);

      if (!await progressFile.exists()) return null;

      String progressJson = await progressFile.readAsString();
      Map<String, dynamic> progress = json.decode(progressJson);
      final entry = progress[comicName];
      if (entry is Map && entry['status'] != null) {
        return entry['status'].toString();
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// 清空所有本地阅读历史/进度（保留书架漫画和其他数据）
  static Future<void> clearAllReadingProgress() async {
    try {
      Directory appDocDir = await getApplicationDocumentsDirectory();
      String progressPath = '${appDocDir.path}/reading_progress.json';
      File progressFile = File(progressPath);
      await _atomicWrite(progressFile, '{}');
    } catch (e) {}
  }

  /// 漫画改名时迁移阅读进度 key（旧名 -> 新名）
  static Future<void> renameProgressKey(String oldName, String newName) async {
    try {
      Directory appDocDir = await getApplicationDocumentsDirectory();
      String progressPath = '${appDocDir.path}/reading_progress.json';
      File progressFile = File(progressPath);

      if (!await progressFile.exists()) return;

      String progressJson = await progressFile.readAsString();
      Map<String, dynamic> progress = json.decode(progressJson);
      if (progress.containsKey(oldName)) {
        progress[newName] = progress.remove(oldName);
        await ComicService._atomicWrite(progressFile, json.encode(progress));
      }
    } catch (e) {}
  }
}

/// 阅读进度条目（comicService 加载全部进度用）
class ReadingProgressEntry {
  final String comicName;
  final int chapter;
  final int image;
  final DateTime? lastReadAt;

  /// 手动阅读状态：'finished' = 阅读完毕，'reading' = 阅读中，null = 自动判定
  final String? status;

  ReadingProgressEntry({
    required this.comicName,
    required this.chapter,
    required this.image,
    this.lastReadAt,
    this.status,
  });
}
