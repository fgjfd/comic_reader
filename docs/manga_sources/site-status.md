# 站点健康报告

| 站点 | ID | 状态 | 首页推荐 | 搜索 | 详情章节 | 封面 | 章节图 | 耗时ms | 检查时间 | 备注 |
|---|---|---|---|---|---|---|---|---:|---|---|
| baozi_crawler | baozi_crawler | 可用 | ✓ | ✓ | ✓ | ✓ | ✓ | 18983 | 2026-12-21T11:37:54.489333Z |  |
| baozimh_crawler | baozimh_crawler | 可用 | ✓ | ✓ | ✓ | ✓ | ✓ | 14188 | 2026-12-21T11:38:08.684181Z |  |
| bilibili_crawler | bilibili_crawler | 可用 | ✓ | ✓ | ✓ | ✓ | skip | 49045 | 2026-12-21T11:38:57.737182Z |  |
| boluobao_crawler | boluobao_crawler | 搜索降级 | ✓ | ✓ | ✗ | ✓ | skip | 23985 | 2026-12-21T11:39:21.732461Z | 部分探针失败，可尝试使用搜索功能 |
| caigle_crawler | caigle_crawler | 可用 | ✓ | ✓ | ✓ | ✓ | ✓ | 31860 | 2026-12-21T11:39:53.603238Z |  |
| favcomic_crawler | favcomic_crawler | 可用 | ✓ | ✓ | ✓ | ✓ | ✓ | - | 2026-12-22（手动实测） | 新域名 kutoon.com，已适配新结构/AES 解密；首页 71 条、分类 36 条、章节图 14 张、下载实测通过 |
| gmh_crawler | gmh_crawler | 可用 | ✓ | ✓ | ✓ | ✓ | ✓ | 14905 | 2026-12-21T11:40:40.543217Z |  |
| haoduoman_crawler | haoduoman_crawler | 可用 | ✓ | ✓ | ✓ | ✓ | ✓ | 18046 | 2026-12-21T11:40:58.599514Z |  |
| kuaikan_crawler | kuaikan_crawler | 可用 | ✓ | ✓ | ✓ | ✓ | ✓ | 32438 | 2026-12-21T11:41:31.060021Z |  |
| manwa1_crawler | manwa1_crawler | 可用 | skip | ✓ | ✓ | ✓ | ✓ | 7203 | 2026-12-21T11:42:07.156456Z | 该站点没有首页推荐，搜索功能可用 |
| manwa2_crawler | manwa2_crawler | 可用 | skip | ✓ | ✓ | ✓ | ✓ | 14687 | 2026-12-21T11:42:21.848808Z | 该站点没有首页推荐，搜索功能可用 |
| manwa3_crawler | manwa3_crawler | 可用 | skip | ✓ | ✓ | ✓ | ✓ | 15312 | 2026-12-21T12:11:04.126615Z | 该站点没有首页推荐，搜索功能可用 |
| manwa4_crawler | manwa4_crawler | 可用 | skip | ✓ | ✓ | ✓ | ✓ | 15952 | 2026-12-21T11:42:59.496816Z | 该站点没有首页推荐，搜索功能可用 |
| tencent_crawler | tencent_crawler | 可用 | ✓ | ✓ | ✓ | ✓ | ✓ | 46827 | 2026-12-21T11:43:46.340751Z |  |
| wmh_crawler | wmh_crawler | 可用 | ✓ | ✓ | ✓ | ✓ | ✓ | - | 2026-12-22（手动实测） | 已修复 `http://m.wmh1234.com` 与 `https://www.wmh1234.com` 回退/重试；章节阅读过滤封面与占位图，实测读取真实 WebP 章节图并完成体检 |

> 报告生成时间：2026-12-21T12:11:04Z（`manwa3_crawler` 于当日 12:11Z 复检通过后合并）。状态含义：可用 / 需登录 / 搜索降级 / 不可用 / 未验证。检查符号：✓ 通过，✗ 失败，skip 按站点能力或加密模式跳过。

## 汇总

- 站点文件总数：**15**（旧拷贝漫画 `mangacopy_crawler` 已按要求彻底删除：爬虫文件、缓存、健康记录与相关 Cookie；其余失效站点保留）
- 可用：**14**（baozi、baozimh、bilibili、caigle、favcomic、gmh、haoduoman、kuaikan、manwa1、manwa2、manwa3、manwa4、tencent、wmh）
- 搜索降级：**1**（boluobao_crawler：首页/搜索/分类可用，详情页当前返回“页面找不到了”）
- 不可用：**0**（原喜漫漫画已迁移到新域名并恢复可用）
- 需登录 / 未验证：0

> 说明：运行时站点 ID 取自 `sites_data/` 文件名（如 `gmh_crawler`）。重新体检：`python -m server.health --site <site_id> --json <out.json>`，或在软件“站点诊断”页点击“全部重新检测”。DrissionPage 浏览器站点建议串行检查（`--concurrency 1`），避免多个调试浏览器互相争用。

## 残余问题与说明

- **哔哩哔哩漫画 `bilibili_crawler`（可用）**：章节图 `image` 检查按设计跳过（`browser_render` / `blob_hook` 加密）；封面校验通过，首页推荐、搜索、详情/章节均通过。已恢复**后台无头浏览器渲染下载**：`create_job` 不再返回 `BROWSER_FALLBACK`，详情页勾选章节加入下载队列后由 `downloader.py` 打开隐藏浏览器渲染并提取图片；仅阅读器内不直接预览（`preview_supported=False`），登录/Cookie 仍通过诊断页管理。
- **菠萝包 `boluobao_crawler`（搜索降级）**：首页/搜索/分类可用；漫画详情页（如 `https://manhua.sfacg.com/mh/BZELW/`）当前由站点返回“页面找不到了”，因此详情/章节不可用、阅读预览关闭；已返回明确的 `NOT_FOUND` 提示，站点恢复后可重检。
- **漫画1234 `wmh_crawler`（可用）**：已修复 `http://m.wmh1234.com` 与 `https://www.wmh1234.com` 回退/重试及章节图过滤（过滤封面与占位图）；实测读取真实 WebP 章节图，体检 home/search/detail/chapters/cover/image 全部通过（首次请求可能较慢）。
- **漫蛙 1–4 `manwa1..4_crawler`（均可用）**：站点没有公开首页推荐，采用 `search_only` 模式（`home` 检查跳过，搜索→详情→选章可用）；后端共用 `https://www.manwacx.cc/`，图片为 AES-CBC 加密并在后端解密/缓存后显示。四者内容相同，属于同一后端的镜像入口。
- **旧拷贝漫画 `mangacopy_crawler` 已删除**：按用户要求彻底移除（爬虫 `.py`、Cookie、媒体/目录缓存、健康记录）；原“拷贝漫画2”已更名为“拷贝漫画”，对应可用站点 `caigle_crawler`。
- **喜漫漫画 `favcomic_crawler`（可用）**：已按新域名 `https://www.kutoon.com/` 重写为 SitePlugin（HTTP 模式，12 个分类），首页/分类/详情/章节图预览与下载均实测通过；章节图片采用按 URL 的 AES-CBC 解密（`data-k` 包装密钥还原），下载计划通过 `decrypt_map` 按图片 URL 注入解密参数。站点健康表旧行尚未重新批量体检，以“重新检测”结果为准。
- **系统范围**：当前仅支持 Win10/11（主 EXE 为 `dist/通用漫画下载器.exe`，WebView2/pywebview 或 --app 回退）。Win7 兼容构建已暂停，不再构建/分发；`通用漫画下载器_win7.spec` 仅留作历史参考。
- **系统范围**：体检只代表 2026-12-21 当前网络/站点结构；漫画站点经常更换域名、反爬或改版，失败时优先以诊断页“重新检测”结果为准。B 站已恢复后台无头浏览器渲染下载（不在阅读器内直接预览）；不可用站点点击会提示使用 VPN。
