# 已知 Bug 修复记录（防复发手册）

> 记录本项目修过的关键 Bug、根因与修复方案，避免再次引入。
> 新增修复时请追加条目：现象 / 根因 / 修复 / 预防规则。

---

## 1. 漫画阅读器返回后"最近阅读"书签未保存到最新位置（已两次复发）

**现象**
- 进入图集漫画阅读器，滑动阅读若干页后点击返回，回到书架/历史后"最近阅读"位置仍是**进入前**的旧位置，本次滑动位置丢失。
- 此问题历史上已修复过一次，后来再次复发（说明当时只修了表面）。

**根因（核心）**
1. `_onPositionChanged`（列表滚动位置监听）在**每一帧**位置变化时都直接调用 `_saveAutoBookmark()`，没有节流。
2. `saveBookmark` 是"读文件 → 内存修改 → 写文件"三步异步操作。快速滑动时多个保存任务**并发执行**，读写交错：
   - 任务 A（旧位置）先启动，任务 B（新位置）后启动；
   - B 先完成写盘（新位置），A 后完成**覆盖写回旧位置** → 最终保存的是旧位置。
3. 返回时 `onPopInvokedWithResult` 里 `await _saveAutoBookmark()` 与滑动中遗留的并发任务交错，同样可能被旧任务覆盖。

**修复（comic_view_page.dart）**
- **防抖**：位置变化只调度 `Timer(500ms)`，滑动停止 500ms 后才写盘一次（`_scheduleAutoBookmark`）。
- **串行化**：保存任务用 `_autoSaveInFlight` + `_autoSavePending` 标志排队，保证同一时刻只有一个写盘任务在途，完成后若期间有新位置变化则再补一次（永远保存最新位置）。
- **返回立即保存**：`onPopInvokedWithResult` 调用 `_flushAutoBookmark()`（取消防抖、立即按串行队列保存）。
- **dispose 清理**：取消防抖 Timer，防止页面销毁后定时器残留。

**预防规则（重要）**
1. **凡是"读-改-写"型文件保存（comics.json / reading_progress.json / bookmarks.json / groups.json），禁止在事件回调里直接无节流调用**，必须防抖 + 串行化。
2. **禁止并发写同一 JSON 文件**——两个异步任务交错读改写必然乱序，后写覆盖先写。
3. 修改阅读器保存逻辑时，先看是否满足：①防抖 ②串行 ③返回路径立即保存 ④dispose 清理。
4. 此模式同样适用于：进度保存、自动书签、自动分组变更。

---

## 2. 删除章节后书类型丢失（被重置为"图集"）

**现象**
- EPUB / PDF / TXT 书删除章节后，该书类型变为"图集"，再次打开走错入口。

**根因**
- `ComicService.deleteChapter` 构造新 `Comic` 时只传了 `name / chapters / originalChapterCount`，**丢失了 `type` 和 `coverImagePath`**，`type` 默认回退为 `'comic'`（图集）。

**修复（comic_service.dart）**
- 构造 `newComic` 时保留 `type`、`coverImagePath`（及全部原字段）。

**预防规则**
- 用 `Comic(...)` 重新构造对象时，必须显式保留所有业务字段；优先考虑给 `Comic` 加 `copyWith`。

---

## 3. 拖拽排序"放下后先回原位再跳新位"闪烁

**现象**
- 交换书/文件夹位置，放下瞬间先显示原位置，随后跳到新位置，闪一下。

**根因**
- `onReorder` 回调写成 `async` 且先 `await` 持久化、**之后才 setState**。`reorderable_grid_view` 包在 onReorder 返回后立即把拖拽项复位回原位 → await 期间显示原位置 → await 完成重建 → 跳新位置。

**修复（home_page / custom_group_page 共 4 处 onReorder）**
- `onReorder` 改为**同步**：先改内存 + `setState`（立即落位），持久化改为后台异步执行（fire-and-forget）。

**预防规则**
- 包（reorderable_grid_view）的 `onReorder` 语义是 **newIndex = 拖拽项占据的目标位置**（不是官方 ReorderableList 的"目标元素位置"），**不要加 `if (newIndex > oldIndex) newIndex -= 1`**，直接 `insert(newIndex.clamp(0, length))`。
- onReorder 内禁止 await 后才 setState。

---

## 4. 拖拽排序后负一页手势永久失效

**现象**
- 拖拽漫画排序一次后，负一页拉不出来（手势被永久屏蔽）。

**根因**
- 拖拽开始置 `_comicDragging = true` 屏蔽负一页手势；包（reorderable_grid_view）的**拖拽取消回调不触发 onReorder**（`_onDragCancel` 不通知用户），标志位残留 true。

**修复（home_page.dart）**
- 置位时启动 5 秒兜底 Timer，异常/取消后自动恢复标志（`_setComicDragging`）。

**预防规则**
- 任何"事件开始置标志、事件结束清标志"的模式，必须给清标志加上兜底（Timer / finally），因为框架回调可能不触发。

---

## 5. 主题切换后弹窗/按钮文字看不清

**现象**
- 深色主题（尤其新增的 15 套）下弹窗、按钮文字看不清。

**根因**
- `ThemeController.toThemeData()` 的 brightness 判断只认 `dark/blueDark`，其余深色主题被当浅色处理 → `ColorScheme.fromSeed` 生成浅色系，Material 组件配色错乱。

**修复（theme_controller.dart）**
- brightness 按主题枚举正确判定（浅色白名单，其余一律深色）；
- `copyWith` 完整覆盖 `onSurfaceVariant / outlineVariant / surfaceContainerLowest~Highest`，让弹窗/面板背景与文字全部走 AppColorScheme。

**预防规则**
- 新增主题时：①枚举加入 `_isDarkMode` 白名单或默认深色；②手动验证弹窗/开关/按钮在深色下的可读性。

---

## 6. 阅读进度 JSON 损坏导致历史记录全部丢失

**现象**
- 某次调整设置后历史记录、最近阅读全部为空（漫画/书架仍在）。

**根因**
- `reading_progress.json` 直接 `writeAsString` 覆盖写入，写入中途被杀/崩溃 → JSON 损坏 → 读取失败 → 显示为空。

**修复（comic_service.dart）**
- 所有数据文件写入改为**原子写**：先写 `.tmp` 再替换目标（`_atomicWrite`）。

**预防规则**
- 数据文件（json）写入必须原子化，禁止直接覆盖写。
