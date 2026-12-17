import Foundation

final class MarkdownWriter {
    private let directoryURL: URL
    private let calendar: Calendar
    private var knownHashesByFile: [URL: Set<String>] = [:]

    init(directoryPath: String, calendar: Calendar = .current) throws {
        directoryURL = URL(fileURLWithPath: directoryPath, isDirectory: true)
        self.calendar = calendar
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )
    }

    @discardableResult
    func write(_ record: CapturedMessageRecord) throws -> Bool {
        let fileDate = record.publishedAt ?? record.capturedAt
        let date = fileDateName(for: fileDate)
        let fileURL = directoryURL.appendingPathComponent("\(date).md")

        var knownHashes = try hashesAlreadyWritten(to: fileURL)
        guard !knownHashes.contains(record.contentHash) else { return false }

        if FileManager.default.fileExists(atPath: fileURL.path) {
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(entry(for: record).utf8))
            try handle.synchronize()
        } else {
            let contents = """
            # 财联社电报 · \(date)

            > 本文件由本地采集器自动生成。时间使用系统本地时区。

            \(entry(for: record))
            """
            try Data(contents.utf8).write(to: fileURL, options: .atomic)
        }
        knownHashes.insert(record.contentHash)
        knownHashesByFile[fileURL] = knownHashes
        return true
    }

    private func hashesAlreadyWritten(to fileURL: URL) throws -> Set<String> {
        if let cached = knownHashesByFile[fileURL] {
            return cached
        }
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            knownHashesByFile[fileURL] = []
            return []
        }

        let contents = try String(contentsOf: fileURL, encoding: .utf8)
        let expression = try NSRegularExpression(
            pattern: #"<!-- cls-message:([0-9a-fA-F]{64}) -->"#
        )
        let range = NSRange(contents.startIndex..., in: contents)
        let hashes = Set<String>(expression.matches(in: contents, range: range).compactMap {
            guard let swiftRange = Range($0.range(at: 1), in: contents) else {
                return nil
            }
            return String(contents[swiftRange]).lowercased()
        })
        knownHashesByFile[fileURL] = hashes
        return hashes
    }

    private func entry(for record: CapturedMessageRecord) -> String {
        let heading = record.displayedTime
            ?? record.publishedAt.map(TimestampFormatter.iso8601.string(from:))
            ?? "未标明发布时间"
        let publishedAt = record.publishedAt
            .map(TimestampFormatter.iso8601.string(from:))
            ?? "未获取"
        let displayedTime = record.displayedTime ?? "未获取"
        let capturedAt = TimestampFormatter.iso8601.string(from: record.capturedAt)
        let quotedContent = blockquote(record.content)
        let rawFence = codeFence(for: record.rawText)

        return """
        <!-- cls-message:\(record.contentHash) -->
        ## \(escapeHeading(heading))

        - 来源：\(record.source)
        - 发布时间：\(publishedAt)
        - 界面时间：\(displayedTime)
        - 采集时间：\(capturedAt)
        - 客户端：`\(record.bundleID)`
        - 提取方式：`\(record.extractionMethod)`
        - 内容哈希：`\(record.contentHash)`

        ### 正文

        \(quotedContent)

        <details>
        <summary>原始辅助功能文本</summary>

        \(rawFence)

        </details>

        ---


        """
    }

    private func fileDateName(for date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    private func blockquote(_ text: String) -> String {
        text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "> \($0)" }
            .joined(separator: "\n")
    }

    private func escapeHeading(_ text: String) -> String {
        text.replacingOccurrences(of: "\n", with: " ")
    }

    private func codeFence(for text: String) -> String {
        let longestRun = text
            .split(separator: "`", omittingEmptySubsequences: false)
            .count - 1
        let fenceLength = max(3, longestRun + 1)
        let fence = String(repeating: "`", count: fenceLength)
        return "\(fence)text\n\(text)\n\(fence)"
    }
}
