# 站点脚本格式（schema = 1）

软件只包含通用解析引擎（`lib/core/sources/script_source.dart`），站点规则写在独立 JSON 文件里：

- 内置脚本：`assets/sources/*.json`
- 用户脚本：在 App「我的 → 在线漫画源」右上角导入，保存到
  `应用文档目录/sources/<id>.json`，同 `id` 覆盖内置脚本。

## 顶层字段

```json
{
  "schema": 1,
  "id": "example",
  "name": "示例站点",
  "baseUrl": "https://example.com/",
  "imageReferer": "https://example.com/",
  "timeoutSeconds": 20,
  "retries": 2,
  "headers": { "User-Agent": "...", "Referer": "https://example.com/" },
  "imageHeaders": { "Referer": "https://example.com/" },
  "imageDecrypt": {
    "type": "aes-cbc",
    "keyUtf8": "32字节密钥字符串",
    "plainPassThrough": true,
    "ivLength": 16
  },
  "speedTest": {
    "request": { "url": "{{base}}", "format": "html", "timeoutSeconds": 8, "retries": 0 }
  },
  "categories": [
    { "id": "rexue", "name": "热血", "tag": "6", "url": "{{base}}category/tags/6", "pageUrl": "{{base}}category/tags/6/page/{{page}}" }
  ],
  "search": {},
  "category": {},
  "home": {},
  "detail": {},
  "images": {}
}
```

- `schema` 必须为 `1`；`id` 只能是字母/数字/下划线/短横线，最长 64；`name`、`baseUrl` 必填。
- `speedTest` 可选：测速请求配置（默认 `GET {{base}}`，超时 8 秒、0 次重试）。
- `imageHostFallbacks` 可选：图片域名故障（如 CDN 返回 525）时按顺序替换协议/主机名重试，
  例如漫蛙配置 `["https://tu.mwzu.cc"]`；只保留原路径与查询参数。
- `categories` 可选：分类列表；`url` 用于第一页，`pageUrl` 可含 `{{page}}` 用于后续分页；
  `tag` 供 POST 型分类接口（如漫蛙 `{{categoryTag}}`）使用。
- `imageDecrypt` 可选；`aes-cbc` 会把响应前 `ivLength` 字节当作 IV，其余密文按 PKCS7 解密，
  密钥可用 `keyUtf8` 或 `keyBase64`；`plainPassThrough=true` 时明文图片直接返回。
- 请求 URL 模板替换变量：`{{base}}`、`{{keyword}}`、`{{keywordUrl}}`、`{{id}}`、`{{comicId}}`、
  `{{chapterId}}`、`{{page}}`、`{{index}}`、`{{categoryUrl}}`、`{{categoryId}}`、`{{categoryName}}`、`{{categoryTag}}`。
- `request` 支持 `"method": "POST"` 与 `"body": {...}`（Map/List 会递归替换模板，纯 `{{page}}` 保持数字类型），
  例如漫蛙分类接口；未配置分类字段时复用 `search.fields`。

## search

```json
"search": {
  "request": { "url": "{{base}}search?q={{keywordUrl}}", "format": "json|html" },
  "items": "data.list",
  "fields": {
    "id": { "path": "id" },
    "title": { "path": "title", "fallbacks": [{ "path": "name" }], "default": "漫画" },
    "author": { "path": "author" },
    "coverUrl": { "path": "cover", "absolute": true },
    "description": { "path": "intro" },
    "tags": { "path": "tags" }
  }
}
```

HTML 时 `items` / `fields` 使用元素选择器（见下）。

## category / home（分类与首页推荐）

```json
"category": {
  "request": { "url": "{{categoryUrl}}", "format": "html", "timeoutSeconds": 12, "retries": 1 },
  "items": { "css": "a.comics-card__poster" }
},
"home": {
  "request": { "url": "{{base}}category/", "format": "html" },
  "items": { "css": "a.comics-card__poster" }
}
```

- 分类请求未写 `fields` 时自动复用 `search.fields`；`fetchCategory(id, page: n)` 在 `n > 1`
  且分类项配置了 `pageUrl` 时改用 `pageUrl`。
- 未配置 `home` 时，漫蛙类脚本会回退到第一个分类的第一页作为推荐。

## detail

```json
"detail": {
  "request": { "url": "{{id}}", "format": "html" },
  "infoRequest": { "url": "{{base}}api/comic/{{id}}", "format": "json" },
  "chaptersRequest": { "url": "{{base}}api/comic/{{id}}/chapters", "format": "json" },
  "fields": {
    "title": { "path": "data.title", "default": "漫画" },
    "author": { "path": "data.author" },
    "coverUrl": { "path": "data.cover", "absolute": true },
    "description": { "path": "data.intro" },
    "tags": { "path": "data.tags" }
  },
  "chapters": {
    "items": "data.list",
    "fields": {
      "id": { "path": "id" },
      "title": { "path": "title", "default": "第{{index}}章" },
      "locked": { "any": [{ "path": "isVip", "truthy": true }, { "path": "coin", "greaterThan": 0 }] },
      "imageCount": { "path": "picCount" }
    },
    "sort": { "path": "sortId", "order": "asc" },
    "reverseWhenDetailUrlMatches": "/comic/\\d+\\.html$"
  }
}
```

- `request` 用于单请求详情；`infoRequest` + `chaptersRequest` 可拆成两次请求（如漫蛙）。
- `moreChapters` 可选：额外章节列表请求（如读漫屋 `POST /morechapter`），包含 `request`、`items`、`fields`；
  追加时按章节 id 去重。若 `chapters.reverseMerged` 为 `true`，合并后会反转章节顺序并重新生成 `index`。
- `detail.extractVars` 可从 `infoRequest` 响应文本提取变量，供 `chaptersRequest` 和字段模板使用，例如：
  ```json
  "extractVars": { "mid": { "regex": "data-mid=[\"']([0-9]+)[\"']", "group": 1 } }
  ```
  随后 `chaptersRequest.url` 可使用 `{{mid}}`；章节字段 `prefix` 可使用 `{{id}}`（如拼接完整章节 URL）。
- 章节 `sort`：JSON 响应使用 `path`（如 `attributes.order`）；HTML 列表可使用
  `{"attr": "href", "regex": "/([0-9]+)\\.html$", "group": 1, "order": "asc"}`。
- 章节字段 `id` 支持绝对地址或相对地址（引擎会按详情/脚本 URL 自动绝对化）；重复章节 id 自动去重。
- 章节字段 `locked` 支持 `any` / `all` / `truthy` / `equals` / `greaterThan` / `lessThan`。

## images

```json
"images": {
  "request": { "url": "{{id}}", "format": "html" },
  "followRedirect": { "regex": "location\\.replace\\(\\s*[\"']([^\"']+)", "maxHops": 3 },
  "items": { "css": "img", "attrNotExists": ["data-mint-comic-cover"] },
  "fields": {
    "url": { "attrs": ["data-src", "data-original", "data-lazy-src", "src"], "absolute": true },
    "width": { "path": "width" },
    "height": { "path": "height" }
  },
  "pagination": { "totalPagesPath": "data.pagination.total_pages", "maxPages": 200 }
}
```

- `followRedirect.regex` 的第 1 个捕获组作为跳转目标，最多跟随 `maxHops` 次（用于章节提示页 `location.replace`）。
- 分页默认只取第 1 页；配置 `pagination` 后按 JSON 里的总页数循环，最多 `maxPages` 页。
- `extractVars`：从章节 HTML 响应中按正则提取变量（如 `data-ms` / `data-cs`），供后续 `apiRequest` 使用：
  ```json
  "extractVars": {
    "ms": { "regex": "data-ms=[\"']([^\"']+)[\"']", "group": 1 }
  },
  "apiRequest": { "url": "https://v2.apikk.top/api/v2/chapter/getinfo?m={{ms}}&c={{cs}}", "format": "json" }
  ```
- `decode`（`type: "apikk-image-payload"`）：解码 `J7r...nQ` 混淆图片列表并补全 CDN 域名：
  `path` 为混淆字符串 JSON 路径，`linePath` 为线路号路径，`hosts` 为线路号到域名的映射、`default` 兜底
  （小包子/G社漫画使用）。该载荷三段数据长度不一定完全相等，数据区也可能碰巧出现 `kD` / `W4s`；
  引擎会枚举附近的三等分候选分隔位置并用 Base64/JSON 解析校验，兼容各种段长分布（含除 3 余 1/2）。
- `embedded`（`type: "aes-params-json"`）：从章节 HTML 匹配内嵌 `params` 字符串，经 JS 转义还原、Base64、
  AES-CBC（`keyHex` 或 `keyUtf8`，数据前 16 字节为 IV、PKCS7）解密为 JSON，再根据
  `imagesPath`/`hostsPath`/`domainPath`/`base64Path` 拼接图片地址（好多漫使用 `keyHex` + 默认 `base64Mode: "decode"`）。
  好国漫使用 `keyUtf8` 与 `base64Mode: "encode"`（接口返回相对路径时先 UTF-8 后 Base64 再拼图床域名）；
  可选 `statusPath`/`blockedStatusValues` 在 `comic_status=down` 时判定下架，`excludeContains` 过滤占位图/logo/avatar。
- `embedded`（`type: "dumanwu-reader"`，别名 `packed-xor-base64-json`）：读漫屋/mmlook 类章节页，
  解包 `eval(function(p,a,c,k,e,d)...)` 后提取 `payloadPattern`（默认 `var __c0rst96="..."`），
  根据 `readerIdPattern` 捕获 `.readerContainer[data-id]` 的下标从 `xorKeys` 取 XOR 密钥，
  依次 Base64 解码 → 循环 XOR → 再次 Base64 解码为 JSON 图片 URL 数组。

## 字段选择器（HTML / JSON 通用能力）

字段值可以是一个 selector 对象；带 `fallbacks` 时主选择器为空才按顺序尝试 fallback，最后才用 `default`。

HTML 示例：

```json
{
  "css": ".comics-detail img",
  "attr": "src",
  "attrs": ["src", "data-src", "data-original", "data-lazy-src"],
  "absolute": true,
  "excludeContains": ["placeholder", "logo"],
  "skipValues": ["作品详情"],
  "classContains": "author",
  "attrRegex": { "src": "zzxxv" },
  "fallbacks": [{ "css": "meta[property=\"og:image\"]", "attr": "content", "absolute": true }]
}
```

支持的过滤/转换：
- 选择：`css`、`attr`、`attrs`、`text`、`classContains`、`classContainsAll`、`idStartsWith`、
  `attrEquals`、`attrContains`、`attrRegex`、`attrNotExists`、`hrefRegexAny`、`hrefNotRegex`、
  `textRegex`、`textNotRegex`、`textNotIn`。
- 变换：`prefix`、`suffix`、`absolute`、`excludeContains`、`skipValues`、`skipRegex`、`regex`、
  `regexGroup`、`replace`、`removePrefixRegex`、`removeRegex`、`splitRegex`、`trim`。
- JSON 路径：`path`（点号路径，支持数组下标如 `data.list.0.title`）；数组列表用 `list` 字段或 `_evaluateList`。

## 导入规则

1. 导入时校验 JSON 可解析、`schema == 1`、`id/name/baseUrl` 合法、`search/detail/images` 为对象。
2. 校验通过后写入 `应用文档目录/sources/<id>.json` 并重新加载脚本列表。
3. 加载顺序：先内置脚本，后用户脚本（同 `id` 用户脚本覆盖内置脚本）。
4. 某个脚本解析失败只跳过该脚本，不影响其他可用站点。
