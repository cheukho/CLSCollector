import Foundation

final class MessageExtractor {
    private let minimumContentLength: Int
    private let includeExpression: NSRegularExpression?

    private let exactIgnoredTexts: Set<String> = [
        "首页", "电报", "要闻", "话题", "盯盘", "行情", "投研", "我的",
        "刷新", "搜索", "设置", "登录", "注册", "展开", "收起", "分享",
        "上一页", "下一页", "加载更多", "暂无数据", "网络异常", "重试",
        "财联社", "7×24", "7x24", "A股", "港股", "美股"
    ]

    init(minimumContentLength: Int, includePattern: String?) throws {
        self.minimumContentLength = minimumContentLength
        if let includePattern {
            includeExpression = try NSRegularExpression(pattern: includePattern)
        } else {
            includeExpression = nil
        }
    }

    func extract(from root: AccessibilityNode, now: Date = Date()) -> [MessageCandidate] {
        var structured: [MessageCandidate] = []
        collectDeepestStructuredRows(from: root, now: now, into: &structured)

        let candidates: [MessageCandidate]
        if structured.isEmpty {
            candidates = fallbackLeafCandidates(from: root, now: now)
        } else {
            candidates = structured
        }

        var seen = Set<String>()
        return candidates.filter { candidate in
            guard isAcceptable(candidate.content) else { return false }
            let key = "\(candidate.displayedTime ?? "")\n\(candidate.content)"
            return seen.insert(key).inserted
        }
    }

    private func collectDeepestStructuredRows(
        from node: AccessibilityNode,
        now: Date,
        into output: inout [MessageCandidate]
    ) {
        let childCandidates = node.children.compactMap {
            structuredCandidate(from: $0, now: now)
        }

        if childCandidates.isEmpty, let candidate = structuredCandidate(from: node, now: now) {
            output.append(candidate)
            return
        }

        node.children.forEach {
            collectDeepestStructuredRows(from: $0, now: now, into: &output)
        }
    }

    private func structuredCandidate(
        from node: AccessibilityNode,
        now: Date
    ) -> MessageCandidate? {
        guard !["AXApplication", "AXWindow", "AXScrollArea"].contains(node.role) else {
            return nil
        }

        let lines = node.combinedLines
        guard lines.count >= 2, lines.count <= 20 else { return nil }

        guard let timeMatch = firstTimeMatch(in: lines) else { return nil }
        let contentLines = lines.enumerated().compactMap { index, line -> String? in
            let cleaned = index == timeMatch.lineIndex
                ? removingFirstTimeToken(timeMatch.token, from: line)
                : line
            guard !cleaned.isEmpty, cleaned != timeMatch.token else { return nil }
            return cleaned
        }
        let content = TextNormalizer.normalize(contentLines.joined(separator: "\n"))
        guard content.count >= minimumContentLength, content.count <= 4_000 else {
            return nil
        }

        return MessageCandidate(
            publishedAt: parseDate(timeMatch.token, relativeTo: now),
            displayedTime: timeMatch.token,
            content: content,
            rawText: lines.joined(separator: "\n"),
            extractionMethod: "structured_accessibility_row"
        )
    }

    private func fallbackLeafCandidates(
        from node: AccessibilityNode,
        now: Date
    ) -> [MessageCandidate] {
        var result: [MessageCandidate] = []

        if node.children.isEmpty {
            for text in node.texts {
                let normalized = TextNormalizer.normalize(text)
                guard normalized.count >= minimumContentLength,
                      normalized.count <= 4_000 else {
                    continue
                }
                let possibleMatch = firstTimeMatch(in: [normalized])
                let match = possibleMatch.flatMap {
                    normalized.trimmingCharacters(in: .whitespacesAndNewlines)
                        .hasPrefix($0.token) ? $0 : nil
                }
                let content = match.map {
                    removingFirstTimeToken($0.token, from: normalized)
                } ?? normalized
                result.append(
                    MessageCandidate(
                        publishedAt: match.flatMap { parseDate($0.token, relativeTo: now) },
                        displayedTime: match?.token,
                        content: content,
                        rawText: normalized,
                        extractionMethod: "accessibility_text_fallback"
                    )
                )
            }
        }

        node.children.forEach {
            result.append(contentsOf: fallbackLeafCandidates(from: $0, now: now))
        }
        return result
    }

    private func isAcceptable(_ content: String) -> Bool {
        guard content.count >= minimumContentLength,
              content.rangeOfCharacter(from: .letters) != nil,
              !exactIgnoredTexts.contains(content) else {
            return false
        }

        if let includeExpression {
            let range = NSRange(content.startIndex..., in: content)
            return includeExpression.firstMatch(in: content, range: range) != nil
        }
        return true
    }

    private struct TimeMatch {
        let token: String
        let lineIndex: Int
    }

    private func firstTimeMatch(in lines: [String]) -> TimeMatch? {
        let patterns = [
            #"20\d{2}[-/.年]\d{1,2}[-/.月]\d{1,2}日?\s+(?:[01]?\d|2[0-3]):[0-5]\d(?::[0-5]\d)?"#,
            #"\d{1,2}月\d{1,2}日\s+(?:[01]?\d|2[0-3]):[0-5]\d(?::[0-5]\d)?"#,
            #"\d{1,2}[-/.]\d{1,2}\s+(?:[01]?\d|2[0-3]):[0-5]\d(?::[0-5]\d)?"#,
            #"(?:[01]?\d|2[0-3]):[0-5]\d(?::[0-5]\d)?"#
        ]

        for (lineIndex, line) in lines.enumerated() {
            for pattern in patterns {
                guard let range = line.range(of: pattern, options: .regularExpression) else {
                    continue
                }
                return TimeMatch(token: String(line[range]), lineIndex: lineIndex)
            }
        }
        return nil
    }

    private func removingFirstTimeToken(_ token: String, from line: String) -> String {
        guard let range = line.range(of: token) else {
            return TextNormalizer.normalize(line)
        }
        var result = line
        result.removeSubrange(range)
        return TextNormalizer.normalize(
            result.trimmingCharacters(in: CharacterSet(charactersIn: "：:·|- "))
        )
    }

    private func parseDate(_ token: String, relativeTo now: Date) -> Date? {
        let normalized = token
            .replacingOccurrences(of: "年", with: "-")
            .replacingOccurrences(of: "月", with: "-")
            .replacingOccurrences(of: "日", with: "")
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ".", with: "-")

        let formats = [
            "yyyy-M-d HH:mm:ss",
            "yyyy-M-d HH:mm",
            "M-d HH:mm",
            "HH:mm:ss",
            "HH:mm"
        ]
        let calendar = Calendar.current

        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.timeZone = .current
            formatter.dateFormat = format

            if format.hasPrefix("yyyy"), let date = formatter.date(from: normalized) {
                return date
            }
            if format.hasPrefix("M-"), let partial = formatter.date(from: normalized) {
                var components = calendar.dateComponents([.month, .day, .hour, .minute], from: partial)
                components.year = calendar.component(.year, from: now)
                if let date = calendar.date(from: components) {
                    return date > now.addingTimeInterval(86_400)
                        ? calendar.date(byAdding: .year, value: -1, to: date)
                        : date
                }
            }
            if format.hasPrefix("HH"), let partial = formatter.date(from: normalized) {
                let time = calendar.dateComponents([.hour, .minute, .second], from: partial)
                var components = calendar.dateComponents([.year, .month, .day], from: now)
                components.hour = time.hour
                components.minute = time.minute
                components.second = time.second
                if let date = calendar.date(from: components) {
                    return date > now.addingTimeInterval(300)
                        ? calendar.date(byAdding: .day, value: -1, to: date)
                        : date
                }
            }
        }
        return nil
    }
}
