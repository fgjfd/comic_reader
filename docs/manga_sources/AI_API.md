# AI API 与自动浏览器检查

本软件提供两套 AI 调用方式，均直接复用软件现有功能：

1. **HTTP REST API**：运行中的软件（或 `python -m server.main --host server --port 0`）在本地 `http://127.0.0.1:<port>/api/...` 提供接口。
2. **MCP stdio server**：`scripts/ai_mcp_server.py`，可直接注册到支持 MCP 的 AI 客户端/Agent。启动时会在进程内启动一个 `AppRuntime`（随机本地端口），退出时自动关闭。

## 认证

所有 `/api/*` 接口都需要本地令牌，支持以下任一方式：

- `X-App-Token: <token>`
- `Authorization: Bearer <token>`
- 首次通过 `/?token=<token>` 下发的 `app_session` Cookie

`token` 来自软件运行目录/启动日志；在 MCP server 内部会自动使用它创建的 runtime token。

## 自描述接口

`GET /api/ai/schema` 返回完整的 AI 工具清单（方法、路径、参数、说明），`GET /api/ai/overview` 返回站点、分类、自动化模式和任务统计。

主要接口：

| 工具 | 方法与路径 | 说明 |
|---|---|---|
| 列出站点 | `GET /api/sites` | 站点名、URL、健康状态、`automation`（`request`/`browser`）、能力、`categories`、`speed_ms`/`speed_samples` 平均加载速度 |
| 上报测速 | `POST /api/sites/{site_id}/speed` | body：`duration_ms`（1–600000）；写入该站点滚动平均加载耗时并持久化 |
| 站点总览 | `GET /api/ai/overview` | 站点 + 分类 + 任务统计 |
| 首页推荐 | `GET /api/sites/{site_id}/home?refresh=0&page=1` | 默认读 24 小时缓存；`refresh=1` 强制重抓；返回 `page`/`has_more` 支持滚动加载 |
| 获取分类 | `GET /api/ai/sites/{site_id}/categories` | 返回爬虫 `.py` 中 `CATEGORIES` 记录的分类 |
| 分类漫画 | `GET /api/ai/sites/{site_id}/categories/{category_id}?page=1&refresh=0` | 返回该分类的漫画列表；默认按分类/页码缓存 24 小时，`refresh=1` 强制重抓；返回 `page`/`has_more` |
| 搜索 | `GET /api/sites/{site_id}/search?q=关键词&page=1` | 搜索站点漫画 |
| 漫画详情 | `GET /api/sites/{site_id}/comics/{comic_ref}?refresh=0` | 元数据 + 全部章节；默认读 24 小时缓存，`refresh=1` 强制重抓 |
| 章节图片 | `GET /api/sites/{site_id}/comics/{comic_ref}/chapters/{chapter_ref}/images?offset=0&limit=20` | 可预览章节图片列表 |
| 创建下载 | `POST /api/jobs` | body：`site_id`, `comic_ref`, `chapter_refs`, `options` |
| 任务列表/详情 | `GET /api/jobs`, `GET /api/jobs/{job_id}` | 队列、历史、进度、ETA |
| 取消/重试/删除 | `POST /api/jobs/{job_id}/cancel`, `POST .../retry-failed`, `DELETE /api/jobs/{job_id}` | 取消立即生效 |
| 读取/打开日志 | `GET /api/ai/jobs/{job_id}/log`, `POST /api/jobs/{job_id}/open-log` | 日志文件在 `data/logs/jobs/<job_id>.log` |
| 浏览器检查 | `POST /api/ai/browser/inspect` | 自动用 Chromium 打开 URL，返回标题/链接/标题元素/图片/高频 class/文本摘要；可保存 HTML 与截图 |
| 健康检查 | `POST /api/health/check`, `GET /api/health/check/status` | 全部/单站检测与持久化进度 |

## 自动打开浏览器查看站点结构

REST：`POST /api/ai/browser/inspect`

```json
{
  "url": "https://manga.bilibili.com/",
  "headless": true,
  "wait_ms": 1500,
  "wait_for": "",
  "scroll": 1,
  "html_path": ".tmp/site.html",
  "screenshot_path": ".tmp/site.png",
  "keep_open_ms": 0,
  "include_all_links": false
}
```

- `headless: false` 会打开可见 Chromium 窗口（配合 `keep_open_ms` 可停留观察）。
- 仅允许公网 `http/https` 地址，拒绝 `localhost`/`127.0.0.1`/私有网段。

CLI：

```bash
python scripts/browser_inspect.py https://www.kuaikanmanhua.com/ --html out.html --screenshot out.png
python scripts/browser_inspect.py https://manga.bilibili.com/ --headed --wait-ms 3000
```

## MCP 配置示例（OpenCode / 兼容 MCP 客户端）

在 `opencode.json` 的 `mcp` 中加入：

```json
{
  "mcp": {
    "comic-downloader": {
      "type": "local",
      "command": ["python", "scripts/ai_mcp_server.py"],
      "enabled": true
    }
  }
}
```

MCP tools 包含：`list_sites`, `get_overview`, `get_home`, `get_categories`, `get_category`, `search`, `get_comic`, `get_chapter_images`, `create_download`, `list_jobs`, `get_job`, `cancel_job`, `retry_failed_job`, `delete_job`, `read_job_log`, `open_job_log`, `health_check`, `health_status`, `inspect_page`。

可以通过环境变量覆盖运行时目录：`COMIC_AI_SITES_DIR`、`COMIC_AI_DATA_DIR`、`COMIC_AI_STATIC_DIR`；也可以设置 `COMIC_AI_BASE_URL` + `COMIC_AI_TOKEN` 让 MCP server 连接已有运行实例。

## 分类机制

- 每个 `sites_data/*_crawler.py` 都记录了站点分类：`CATEGORIES = [{'id': ..., 'name': '热血', 'url': ...}, ...]`（如无公开分类则记录空列表）。
- `CATEGORY_CONFIG` 指定分类页抓取模式（`http`/`browser`）及通用解析器选项；`SitePlugin.get_category_feed()` 使用 `server/category_parser.py` 通用解析器，自动合并分离的封面/标题链接、解析懒加载封面（`data-original`/`data-src`/`background-image`）、过滤导航和重复项。
- 前端站点首页在推荐上方显示“首页推荐 + 全部分类”标签，点击分类按需请求 `/api/ai/sites/{site_id}/categories/{category_id}` 并切换展示；无分类数据的站点回退到首页多分区标签。

## 批量测试脚本

```bash
# 默认验证站点列表、首页、分类、搜索、首个漫画详情与章节图片
python scripts/ai_smoke_test.py --refresh --output .tmp_ai_smoke_result.json

# 只测指定站点
python scripts/ai_smoke_test.py --sites bilibili_crawler,kuaikan_crawler
```

测试结果写入 JSON（每个站点耗时、数量、错误、分类与封面状态），可用于回归比较。
