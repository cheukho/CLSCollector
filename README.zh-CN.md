# CLSCollector

[English](README.md) · 简体中文

通过 macOS 辅助功能读取财联社桌面端电报，自动去重并归档到 SQLite 和按日生成的 Markdown 文件。

采集器由 Swift 编写，运行在打开财联社客户端的 Mac 上。它监听系统辅助功能事件，并默认每两秒补扫一次。SQLite 适合查询和导出，Markdown 适合直接阅读和归档。采集和存储都在本机完成。

## 快速开始

- macOS 12 或更高版本
- 支持 Swift 5.9 或更新版本的 Xcode 或 Command Line Tools
- 财联社 macOS 桌面客户端

打开财联社并进入「电报」页面，然后在项目根目录执行以下命令。

```bash
swift build -c release
.build/release/cls-collector --once --verbose
```

首次运行时，在「系统设置 → 隐私与安全性 → 辅助功能」中允许当前终端或 `cls-collector`，然后重新运行上面的采集命令。看到「新增」日志后，可以用下面的命令持续采集，按 `Control-C` 停止。

```bash
./start.command
```

也可以在 Finder 中双击 `start.command`。脚本会在可执行文件缺失时自动构建。

## 默认输出

```text
data/
├── cls_messages.sqlite3
└── markdown/
    ├── 2026-07-23.md
    └── 2026-07-24.md
```

Markdown 优先按发布时间归档，缺少发布时间时按采集时间归档。SQLite 和 Markdown 使用同一个内容哈希去重。采集数据保存在 `data/`，该目录已被 Git 忽略。

## 常用选项

以下命令在项目根目录运行。

| 选项 | 用途 |
| --- | --- |
| `--once` | 扫描一次后退出 |
| `--db PATH` | 指定 SQLite 文件 |
| `--md-dir PATH` | 指定 Markdown 输出目录 |
| `--no-markdown` | 只写 SQLite |
| `--include-regex REGEX` | 仅保存正文命中正则的采集结果 |
| `--poll-interval SECONDS` | 调整兜底扫描间隔，默认 2 秒，最短 0.5 秒 |
| `--verbose` | 显示诊断日志 |
| `--help` | 查看全部参数 |

例如，用以下命令筛选包含「公告」或「回购」的消息。

```bash
.build/release/cls-collector --include-regex '公告|回购'
```

筛选规则适用于扫描结果。启动时从 SQLite 回填到 Markdown 的历史记录沿用此前的采集结果。

## Markdown 格式

每个日期对应一个文件，每条消息使用完全相同的字段模板：

```markdown
<!-- cls-message:内容哈希 -->
## 14:31

- 来源：财联社
- 发布时间：2026-07-23T14:31:00.000+08:00
- 界面时间：14:31
- 采集时间：2026-07-23T14:31:02.000+08:00
- 客户端：`com.cailianpress.CalilianPress`
- 提取方式：`structured_accessibility_row`
- 内容哈希：`...`

### 正文

> 电报正文
```

文件中还会折叠保存 `raw_text` 原始辅助功能文本，便于以后检查提取结果。
隐藏的 `cls-message` 标记用于幂等去重；重复扫描不会重复追加同一条消息。
采集器每次启动还会检查 SQLite 中的历史记录，并自动回填尚未写入 Markdown
的消息。

## 查询数据

```bash
sqlite3 ./data/cls_messages.sqlite3 \
  "SELECT displayed_time, content FROM telegram_messages ORDER BY id DESC LIMIT 20;"
```

导出 CSV：

```bash
sqlite3 -header -csv ./data/cls_messages.sqlite3 \
  "SELECT * FROM telegram_messages ORDER BY id;" > cls_messages.csv
```

## 数据字段

- `published_at`：根据界面时间推断出的本地时区时间
- `displayed_time`：界面上原始时间字符串
- `content`：去除时间后的正文
- `content_hash`：用于幂等去重的 SHA-256
- `extraction_method`：结构化行识别或文本兜底
- `captured_at`：实际采集时间
- `raw_text`：该界面节点的原始组合文本，便于排查

如果财联社只显示 `HH:mm`，程序会使用当天日期；若时间比当前时间晚超过五
分钟，会按前一天处理，以兼容跨午夜运行。

## 排查与使用范围

如果没有采集到消息，先打开财联社的「电报」页面并确认辅助功能权限，再运行：

```bash
.build/release/cls-collector --dump-tree
```

如果输出只有窗口标题或按钮，先确认客户端已经加载电报，再检查辅助功能树。采集范围取决于客户端暴露的界面内容，客户端更新、页面切换或列表只加载部分消息都可能影响采集。调试输出可能含有当前窗口的文本，分享前请检查内容。

采集依赖 macOS 图形会话和正在运行的桌面客户端。常见的 Linux 云服务器与 Docker 容器可以接收已导出的文件，采集器需要在 Mac 上运行。

请在你有权保存和使用相关内容的范围内运行，并遵守财联社的用户协议和内容使用规则。

## 测试

```bash
swift test
```

## 许可证

项目代码采用 [MIT License](LICENSE)。财联社客户端和电报内容各自适用原有权利规则。
