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
- `reference/sites_data/`：15 个站点 `*_crawler.py` 参考实现（本目录内为较早副本；
  小包子 `baozimh`、G社漫画 `gmh`、好多漫 `haoduoman` 的最新版参考已改为纯 HTTP 可解码，
  当前 Flutter 脚本已按最新版算法实现）

## 当前状态（Flutter 端）

已改为**软件与站点脚本分离**的可插拔架构（`assets/sources/*.json` + 通用引擎
`lib/core/sources/script_source.dart`），只保留**无需登录且较可用**的站点，并全部通过真实接口冒烟：

- `manwa1.json` / `manwa2.json` / `manwa3.json`：漫蛙1 / 漫蛙2 / 漫蛙3，保留为独立源项（各自测速），
  公开 API + AES-256-CBC 图片解密 + 分类浏览/首页推荐
- `caigle.json`：拷贝漫画（公开 SSR HTML + 分类浏览/首页推荐）
- `wmh.json`：漫画1234（移动公开 HTML + `location.replace` 跳转跟随 + 章节反转 + 分类/推荐）
- `baozimh.json`：小包子（公开 SSR HTML + `v2.apikk.top` 章节/图片接口 + J7r 变长分段混淆图片列表解码 + 分类/推荐）
- `gmh.json`：G社漫画（移动公开 HTML + `v2.apikk.top` 章节/图片接口 + J7r 变长分段混淆图片列表解码 + 分类/推荐）
- `haoduoman.json`：好多漫（公开 HTML + 章节页内嵌 `params` AES-CBC 本地解密 + 分类/推荐）
- `haoguoman8_crawler.json`：好国漫（公开 SSR HTML + 搜索/24 个国家与题材分类/首页推荐/详情章节，UTF-8 密钥 AES-CBC 解密章节图片参数，图片必须携带站点 Referer）
- `dumanwu.json`：读漫屋（移动端搜索 JSON/首页/16 个分类，桌面详情 + `/morechapter` 合并完整章节，解包 eval + `__c0rst96` XOR/Base64 图片列表）

在线阅读器顶栏新增星标收藏并自动记录当前章节/图片位置；历史页合并本地与在线阅读记录，
「我的 → 我的收藏」点击条目可重新获取详情并定位到上次阅读章节/图片。数据持久化到
`online_reading.json`，采集/收藏逻辑在 `lib/core/utils/online_reading_manager.dart`。

在线源页同时提供「全部源」并发聚合搜索（单站点 9 秒超时、先返回先显示、标题/作者去重）、
内存搜索缓存（5 分钟）、HTTP keep-alive 复用，以及「站点测速」弹窗（显示各站毫秒延迟与最快站点）。
下载改为全局后台队列（`lib/core/utils/download_manager.dart`）：最多同时 3 个任务，新任务排到队尾不暂停当前任务；
支持暂停、继续、重试、取消，任务持久化并在下次启动自动恢复、跳过已下载图片续传。新下载漫画前 10 章完成后
即在书架生成，之后逐章增量追加并保留源站原始章节号（第 50～100 章可从第 50 章开始阅读，缺章自动跳过）；
同源/同名下载漫画入库时提示合并到已有漫画或另开一本，重复章节临时目录下载成功后原子替换，本地导入漫画不受影响。

已移除：
- 喜漫 favcomic（需要登录 `REQUIRES_LOGIN=True`）
- 腾讯动漫 tencent（需要登录 `REQUIRES_LOGIN=True`）
- 包子漫画 baozi（部分漫画详情 SSR 章节为空，不稳定）
- 菠萝包 / 快看 / B站（详情或章节图依赖浏览器 JS/登录，无法稳定直连）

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
- **小包子 `baozimh`**：首页/搜索/分类解析 `/manga/{slug}` 卡片；详情页 `og:image` 封面与 `data-mid`，
  章节列表走 `https://v2.apikk.top/api/manga/get?mid={{mid}}&mode=all`（按 `attributes.order` 排序），
  章节页取 `data-ms`/`data-cs` 调用 `/api/v2/chapter/getinfo` 解码 `J7r...nQ` 图片列表（三段长度不等时
  按候选分隔位置校验 Base64/JSON，兼容乱序列表），按 `line` 选择 `c-nd2-1.6wm.top` / `c-nd3-1.6wm.top` 域名。
- **G社漫画 `gmh`**：与 `baozimh` 同接口体系，域名 `https://m.g-mh.org/`，
  章节列表走 `/api/v2/manga/get?mid={{mid}}&mode=all`，章节/图片解码流程相同。
- **好多漫 `haoduoman`**：首页/搜索/分类解析 `/manhua/{id}` 卡片；详情页 `h1.metas-title` /
  `.metas-image img`，章节列表 `ul.comic-chapters li a` 按 URL 末尾数字排序；
  章节页 `params = '...'` → JS 字符串反转义、Base64、AES-CBC（key hex
  `355626526f52254a6640704a50796446`，前 16 字节 IV）解密为 JSON 后拼接图片地址。
- **好国漫 `haoguoman8_crawler`**：首页解析 `.comic-item a` 卡片；搜索/分类解析 `.is-comic-list .media`
  （标题 `a.title`、封面 `.media-left .image` 的 `data-original`）；详情 `h1.metas-title`、
  `.metas-image img`、作者/简介/题材、`ul.comic-chapters li a`（DOM 顺序即 01→N，附数字排序兜底）；
  章节页 `params = '...'` → JS 反转义、Base64、AES-CBC（key UTF-8 `5V&RoR%Jf@pJPydF`，前 16 字节 IV），
  解密 `chapter_images` 优先使用完整 URL，相对路径按 `images_base64` 规则（编码模式）拼图床域名；
  `comic_status=down` 章节直接判为下架，过滤 logo/avatar/placeholder/blank.gif/spacer 占位图；
  封面与章节图片请求均携带 `Referer: https://www.haoguoman8.com/`。
- **读漫屋 `dumanwu`**：移动端 `http://m.dumanwu1.com/` 首页解析 `div.view-list ul.view-ul li a`；
  `POST /s`（表单 `k={{keywordUrl}}`）返回 JSON 搜索列表；分类 `POST /data/sort`（`s={{categoryTag}}&p={{page}}`）；
  详情用桌面 `http://www.dumanwu1.com/{{id}}/` 解析 `.comicInfo` 元数据与 `.chapterlistload` 初始章节，
  再 `POST /morechapter`（`id={{id}}`）取旧章节，合并去重后反转成正序（示例《全知读者视角》共 323 章）；
  章节页为移动端页面，解包 `eval(function(p,a,c,k,e,d)...)` 得到 `var __c0rst96="..."`，
  以 `.readerContainer[data-id]` 选择 XOR 密钥（`smkhy258`/`smkd95fv`/`md496952`/`cdcsdwq` 等 0~9），
  Base64 → XOR → Base64 → JSON 得到 `shimolife.com` 图片地址。站点仅支持 HTTP，`AndroidManifest.xml`
  已开启 `usesCleartextTraffic="true"`。
- **在线阅读记录与收藏**：阅读器按章节/图片记录位置，收藏与历史保存到 `online_reading.json`；
  「我的 → 我的收藏」点击可回到上次阅读位置。
- **后台下载到书架**：按本地漫画目录结构保存到 `comics/<书名>/`，生成 `Comic/Chapter/ComicImage`
  并交给 `ComicManager.addComic` 入库；未完成任务持久化在 `download_tasks.json`，重启后自动继续并跳过已有图片。
  多个下载任务按加入顺序排队，最多同时下载 3 个任务；新任务不会暂停进行中的任务，各任务写入独立目录。
  单章/部分图片失败（如源站缺图返回空图片）时保留成功章节并记录异常，不整本失败。

## 扩展新站点（脚本方式）

- 内置脚本：在 `assets/sources/` 新增 `<id>.json`，并在 `SourceRegistry.builtinScriptNames` 登记。
- 用户脚本：手机导入 JSON 即可，无需重新发版。
- 仅保留无需登录、公开可访问的页面/接口；不要绕过付费/登录限制；章节必须取完整目录，
  避免混入“最新章节”区域。

## 合规提示

仅用于个人学习与备份可公开访问的内容，请遵守当地法律法规和各站点用户协议，
不要高频抓取或绕过付费/登录限制；下载内容请于 24 小时内删除并支持正版。
遇到版权问题请联系对应站点或原插件作者处理。
