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

## 移植状态（Flutter 端）

已移植并通过真实接口冒烟测试：
- `ManwaSource`：漫蛙1–4（同一 API + AES-256-CBC）
- `BaoziSource`：包子漫画（HTTP HTML；部分漫画详情页章节由站点动态加载时可能为空）
- `CaigleSource`：拷贝漫画（HTTP SSR HTML）
- `WmhSource`：漫画1234（移动 HTTP + JS 跳转跟随）
- `FavcomicSource`：喜漫漫画（会员锁定 + `data-k` 密钥解包 + AES-128-CBC 图片解密）
- `TencentSource` + `tencent_js_eval.dart`：腾讯动漫（nonce JS 表达式求值 + DATA 字符移位解码）

暂未移植（需要浏览器/JS 运行时或接口已失效）：
- 菠萝包：详情页改版返回“页面找不到了”，章节图依赖浏览器网络拦截 `getPics`
- 快看漫画：搜索为 JSON，但详情/章节图依赖执行 `window.__NUXT__` 表达式（或浏览器回退）
- 小包子 / 哔哩哔哩漫画 / G社漫画 / 好多漫：页面 JS 解密或登录渲染

## 移植到本 App 的方式

Flutter 端抽象接口见 `lib/core/sources/comic_source.dart`，已移植源均实现该接口：

1. **搜索**：`GET https://www.manwacx.cc/api/search?keyword=...`
2. **详情/章节**：`GET /api/comic/{id}` + `GET /api/comic/{id}/chapters`（按 `sortId` 升序）
3. **章节图片**：`GET /api/comic/image/{cid}?page=1&page_size=100`（分页，取 `data.images`）
4. **图片下载**：带 `Referer: https://www.manwacx.cc/` 和桌面 UA；图片可能是明文，
   也可能是 AES-256-CBC 加密（前 16 字节为 IV；密钥为
   `0B6666A0-BB59-1381-B746-a0E4C9AC` 的 UTF-8 字节，PKCS7 填充），解密后为
   WebP/JPEG/PNG；封面同样适用此规则。
5. **下载到书架**：按现有本地漫画目录结构保存到
   `应用文档目录/comics/<书名>/...`，生成 `Comic/Chapter/ComicImage` 并交给
   `ComicManager.addComic` 入库，随后复用现有 `ComicDetailPage` / `ComicViewPage`
   离线阅读（支持现有缩放、色彩增强、进度与书签）。
6. **限制**：`isVip=true` 或 `coin>0` 的章节标记为锁定，默认不下载；
   仅读取公开页面/公开章节，不绕过登录或付费限制。

## 其它站点扩展建议

- HTML 站点（包子、拷贝、漫画1234 等）：可用 `http` + `html`（CSS 选择器）或
  `xml`/XPath 包按 `CRAWLER_GUIDE.md` 的规则解析；章节必须以完整「章节目录」
  为准，不要混入「最新章节」区域。
- 防盗链图片：`Image.network` 或 `http.get` 需携带对应 `Referer`；
  若需长期在线看，可加本地磁盘 LRU 缓存/下载队列。
- Cookie/登录站点：后续可增加 Cookie 输入与本地加密存储（原项目仅保存在本机）。
- 浏览器解密站点（B站、小包子、G社、好多漫）：需 WebView + JS 执行环境或
  单独逆向解密算法，复杂度与维护成本更高，建议作为后续独立迭代。

## 合规提示

仅用于个人学习与备份可公开访问的内容，请遵守当地法律法规和各站点用户协议，
不要高频抓取或绕过付费/登录限制；下载内容请于 24 小时内删除并支持正版。
遇到版权问题请联系对应站点或原插件作者处理。
