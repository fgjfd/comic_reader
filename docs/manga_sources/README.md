# 漫画源参考资料（来源：My Project / 通用漫画下载器）

本目录保存从本地 `E:\app\PycharmProject\my_project\通用漫画下载器`（以及
`app检测/venera_official_sources`）复制过来的漫画源相关文档与参考实现，
用于在本 Flutter 项目中实现「在线漫画源 → 下载到书架 → 离线阅读」。

> 原项目 README 标注开源协议为 MIT，仅用于学习交流；本目录不包含任何 Cookie、
> 登录凭据、下载的漫画图片或第三方站点私有数据。

## 复制内容

- `SOURCE_DOWNLOADER_README.md`：通用漫画下载器项目说明（15 个站点、功能特性）
- `CRAWLER_GUIDE.md`：站点爬虫开发契约、章节解析硬性规则、常见坑
- `site-status.md` / `AI_API.md`：站点状态与接口说明
- `LEGAL.md`：原项目使用规范、免责声明与侵权处理说明
- `VENERA_OFFICIAL_SOURCE_ANALYSIS.md`：Venera 官方源（API 签名、HTML 解析、CDN 替换）分析
- `reference/server/`：`models.py`、`plugin_base.py`、`refs.py`、`plugin_support/*` 参考实现
- `reference/sites_data/`：15 个站点 `*_crawler.py` 参考实现
  - 纯 Request（`NEEDS_BROWSER=False`）：包子漫画 `baozi`、菠萝包 `boluobao`、
    拷贝漫画 `caigle`、喜漫 `favcomic`、快看 `kuaikan`、漫蛙1–4 `manwa1..4`、
    腾讯动漫 `tencent`、漫画1234 `wmh`
  - 需要浏览器/页面 JS：小包子 `baozimh`、哔哩哔哩漫画 `bilibili`、
    G社漫画 `gmh`、好多漫 `haoduoman`（章节图由 JS 动态解码，Flutter 端如需支持
    需接入 WebView/JS 运行时或逆向出对应解密算法）

## 当前状态（Flutter 端）

已改为**软件与站点脚本分离**的可插拔架构（`assets/sources/*.json` + 通用引擎
`lib/core/sources/script_source.dart`），只保留**无需登录且较可用**的站点，并全部通过真实接口冒烟：

- `manwa1.json` / `manwa2.json` / `manwa3.json`：漫蛙1 / 漫蛙2 / 漫蛙3，保留为独立源项（各自测速），
  公开 API + AES-256-CBC 图片解密 + 分类浏览/首页推荐
- `caigle.json`：拷贝漫画（公开 SSR HTML + 分类浏览/首页推荐）
- `wmh.json`：漫画1234（移动公开 HTML + `location.replace` 跳转跟随 + 章节反转 + 分类/推荐）

在线源页同时提供「全部源」并发聚合搜索（单站点 9 秒超时、先返回先显示、标题/作者去重）、
内存搜索缓存（5 分钟）、HTTP keep-alive 复用，以及「站点测速」弹窗（显示各站毫秒延迟与最快站点）。
下载改为全局后台队列（`lib/core/utils/download_manager.dart`）：首页横幅与「我的 → 下载管理」显示
速度/剩余时间/进度，支持暂停、继续、重试、取消，任务持久化并在下次启动自动恢复、跳过已下载图片续传。

已移除：
- 喜漫 favcomic（需要登录 `REQUIRES_LOGIN=True`）
- 腾讯动漫 tencent（需要登录 `REQUIRES_LOGIN=True`）
- 包子漫画 baozi（部分漫画详情 SSR 章节为空，不稳定）
- 菠萝包 / 快看 / 小包子 / B站 / G社 / 好多漫（详情或章节图依赖浏览器 JS/登录，无法稳定直连）

脚本格式详见 `PLUGIN_SCRIPT_FORMAT.md`：支持从手机导入 JSON 后进行 schema 校验、
自动识别 `id`/`name` 并保存到应用文档目录 `sources/`，同 id 覆盖内置脚本。

## 内置站点脚本要点

- **漫蛙1/2/3 `manwa1..3`**：`GET /api/search?keyword=` → `GET /api/comic/{id}` + `/chapters`
  （按 `sortId` 升序）→ `GET /api/comic/image/{cid}?page=1&page_size=100`。
  分类：`POST /api/cate/{tag}`（JSON 请求体，含 `page.page/pageSize`），首页推荐取「热血」分类首屏。
  图片需带 `Referer: https://www.manwacx.cc/`；图片/封面可能是明文或 AES-256-CBC
  （前 16 字节为 IV，密钥为 `0B6666A0-BB59-1381-B746-a0E4C9AC` 的 UTF-8 字节，PKCS7，
  解密后为 WebP/JPEG/PNG）；`isVip=true` 或 `coin>0` 标记锁定。
- **拷贝漫画 `caigle`**：`/search/{kw}.html` 的 `a.comics-card__poster` → 详情
  `h1` / `.comics-detail img` 封面 / `div.switch-books.list a.comics-chapters__item`
  → 章节 `img.lazy-read` / `img[data-original]` 的 `data-original`。
  分类：`/category/tags/{tag}`（翻页 `/page/{{page}}`）；首页推荐：`/category/`。
- **漫画1234 `wmh`**：`/search?key=` → 详情标题 `h2#mintWorkTitle` / 封面
  `img.mint-work-cover` → 完整目录（新式 `/comic/{id}.html` 页面为倒序，需反转）
  → 章节页跟随 `location.replace(...)` 跳转 → 排除 `data-mint-comic-cover` 元数据封面后取章节图。
  分类：`/category/tags/{tag}`（翻页 `/page/{{page}}`）；首页推荐：站点首页卡片。
  请求超时约 30s（较快超时偶发失败）。
- **后台下载到书架**：按本地漫画目录结构保存到 `comics/<书名>/`，生成 `Comic/Chapter/ComicImage`
  并交给 `ComicManager.addComic` 入库；未完成任务持久化在 `download_tasks.json`，重启后自动继续并跳过已有图片。

## 扩展新站点（脚本方式）

- 内置脚本：在 `assets/sources/` 新增 `<id>.json`，并在 `SourceRegistry.builtinScriptNames` 登记。
- 用户脚本：手机导入 JSON 即可，无需重新发版。
- 仅保留无需登录、公开可访问的页面/接口；不要绕过付费/登录限制；章节必须取完整目录，
  避免混入“最新章节”区域。

## 合规提示

仅用于个人学习与备份可公开访问的内容，请遵守当地法律法规和各站点用户协议，
不要高频抓取或绕过付费/登录限制；下载内容请于 24 小时内删除并支持正版。
遇到版权问题请联系对应站点或原插件作者处理。
