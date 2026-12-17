import Foundation

struct Configuration {
    static let defaultBundleID = "com.cailianpress.CalilianPress"

    var bundleID = defaultBundleID
    var databasePath = "./data/cls_messages.sqlite3"
    var markdownDirectory = "./data/markdown"
    var writeMarkdown = true
    var pollInterval: TimeInterval = 2
    var minimumContentLength = 10
    var includePattern: String?
    var dumpTree = false
    var runOnce = false
    var promptForAccessibility = true
    var verbose = false

    static func parse(_ arguments: [String]) throws -> Configuration {
        var configuration = Configuration()
        var index = 0

        func requireValue(for option: String) throws -> String {
            let valueIndex = index + 1
            guard valueIndex < arguments.count else {
                throw CLIError("选项 \(option) 缺少参数")
            }
            index = valueIndex
            return arguments[valueIndex]
        }

        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--bundle-id":
                configuration.bundleID = try requireValue(for: argument)
            case "--db":
                configuration.databasePath = try requireValue(for: argument)
            case "--md-dir":
                configuration.markdownDirectory = try requireValue(for: argument)
            case "--no-markdown":
                configuration.writeMarkdown = false
            case "--poll-interval":
                let raw = try requireValue(for: argument)
                guard let value = TimeInterval(raw), value >= 0.5 else {
                    throw CLIError("--poll-interval 必须是不小于 0.5 的数字")
                }
                configuration.pollInterval = value
            case "--min-length":
                let raw = try requireValue(for: argument)
                guard let value = Int(raw), value >= 1 else {
                    throw CLIError("--min-length 必须是正整数")
                }
                configuration.minimumContentLength = value
            case "--include-regex":
                configuration.includePattern = try requireValue(for: argument)
            case "--dump-tree":
                configuration.dumpTree = true
            case "--once":
                configuration.runOnce = true
            case "--no-prompt":
                configuration.promptForAccessibility = false
            case "--verbose", "-v":
                configuration.verbose = true
            case "--help", "-h":
                throw CLIHelp.requested
            default:
                throw CLIError("未知选项：\(argument)")
            }
            index += 1
        }

        if let pattern = configuration.includePattern {
            do {
                _ = try NSRegularExpression(pattern: pattern)
            } catch {
                throw CLIError("--include-regex 不是有效的正则表达式：\(error.localizedDescription)")
            }
        }

        configuration.databasePath = NSString(
            string: configuration.databasePath
        ).expandingTildeInPath
        configuration.markdownDirectory = NSString(
            string: configuration.markdownDirectory
        ).expandingTildeInPath
        return configuration
    }

    static let usage = """
    财联社电报采集器

    用法：
      cls-collector [选项]

    选项：
      --db PATH               SQLite 文件路径（默认 ./data/cls_messages.sqlite3）
      --md-dir PATH           Markdown 输出目录（默认 ./data/markdown）
      --no-markdown           只写 SQLite，不生成 Markdown
      --bundle-id ID          目标 App Bundle ID
      --poll-interval SECONDS 兜底扫描间隔，最小 0.5 秒（默认 2）
      --min-length NUMBER     正文最小字符数（默认 10）
      --include-regex REGEX   只保存匹配正则表达式的正文
      --dump-tree             打印当前窗口辅助功能树后退出
      --once                  扫描一次并退出
      --no-prompt             不主动弹出辅助功能授权提示
      --verbose, -v           输出诊断日志
      --help, -h              显示帮助
    """
}

struct CLIError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

enum CLIHelp: Error {
    case requested
}
