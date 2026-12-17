# 财联社电报采集器（macOS）

这是一个本地 macOS 命令行程序。它在财联社桌面客户端运行时，通过系统
Accessibility API 读取电报列表，识别新增消息，去重后同时保存到 SQLite 和
按日期组织的 Markdown 文件。

它不会解包或修改财联社客户端，也不会拦截网络通信。请仅在获得相应授权、
遵守财联社用户协议和内容使用规则的前提下使用。

## 环境

- macOS 12 或更高版本
- Xcode Command Line Tools
- 财联社桌面客户端（默认 Bundle ID：
  `com.cailianpress.CalilianPress`）

## 构建

从包含 `CLSCollector` 的目录执行：

```bash
cd CLSCollector
swift build -c release
```

生成的程序位于：

```text
.build/release/cls-collector
```

## 第一次运行与授权

也可以在 Finder 中直接双击 `start.command`。它会在需要时构建程序，然后启动
采集器。

先打开财联社并进入“电报”页面，然后运行：

```bash
.build/release/cls-collector --db ./data/cls_messages.sqlite3 --verbose
```

默认输出：

```text
data/
├── cls_messages.sqlite3
└── markdown/
    ├── 2026-07-23.md
    └── 2026-07-24.md
```

macOS 会提示辅助功能权限。打开：

```text
系统设置 → 隐私与安全性 → 辅助功能
```

允许当前使用的终端；如果你从 Finder 或常驻服务直接运行采集器，则添加
`.build/release/cls-collector`。授权后退出采集器并重新运行。

程序会一直等待财联社启动，并通过辅助功能事件与每两秒一次的兜底扫描采集
消息。按 `Control-C` 停止。

## 验证界面是否可读

如果数据库没有数据，先在财联社的电报页面执行：

```bash
.build/release/cls-collector --dump-tree
```

输出中应当能看到电报时间和正文。如果只有按钮、窗口标题而没有正文，说明
当前版本的财联社没有把正文暴露到辅助功能树，需要改用 OCR 或经授权的数据
接口。

扫描一次并退出：

```bash
.build/release/cls-collector --once --verbose
```

只采集包含特定关键词的电报：

```bash
.build/release/cls-collector \
  --include-regex '涨停|公告|业绩|回购' \
  --db ./data/cls_messages.sqlite3
```

修改 Markdown 输出目录：

```bash
.build/release/cls-collector --md-dir /path/to/notes/财联社
```

如果临时只需要 SQLite：

```bash
.build/release/cls-collector --no-markdown
```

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
