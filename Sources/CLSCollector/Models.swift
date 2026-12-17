import CryptoKit
import Foundation

struct AccessibilityNode {
    let role: String
    let texts: [String]
    let children: [AccessibilityNode]

    var combinedLines: [String] {
        var result: [String] = []
        var seen = Set<String>()

        func append(_ value: String) {
            let normalized = TextNormalizer.normalize(value)
            guard !normalized.isEmpty, seen.insert(normalized).inserted else {
                return
            }
            result.append(normalized)
        }

        texts.forEach(append)
        children.flatMap(\.combinedLines).forEach(append)
        return result
    }
}

struct MessageCandidate: Equatable {
    let publishedAt: Date?
    let displayedTime: String?
    let content: String
    let rawText: String
    let extractionMethod: String
}

struct CapturedMessageRecord {
    let source: String
    let bundleID: String
    let publishedAt: Date?
    let displayedTime: String?
    let content: String
    let contentHash: String
    let extractionMethod: String
    let capturedAt: Date
    let rawText: String

    init(
        source: String,
        bundleID: String,
        publishedAt: Date?,
        displayedTime: String?,
        content: String,
        contentHash: String,
        extractionMethod: String,
        capturedAt: Date,
        rawText: String
    ) {
        self.source = source
        self.bundleID = bundleID
        self.publishedAt = publishedAt
        self.displayedTime = displayedTime
        self.content = content
        self.contentHash = contentHash
        self.extractionMethod = extractionMethod
        self.capturedAt = capturedAt
        self.rawText = rawText
    }

    init(
        candidate: MessageCandidate,
        bundleID: String,
        capturedAt: Date = Date()
    ) {
        source = "财联社"
        self.bundleID = bundleID
        publishedAt = candidate.publishedAt
        displayedTime = candidate.displayedTime
        content = candidate.content
        extractionMethod = candidate.extractionMethod
        self.capturedAt = capturedAt
        rawText = candidate.rawText

        let publishedKey = candidate.publishedAt.map {
            TimestampFormatter.iso8601.string(from: $0)
        } ?? candidate.displayedTime ?? ""
        let hashInput = [publishedKey, candidate.content].joined(separator: "\n")
        let digest = SHA256.hash(data: Data(hashInput.utf8))
        contentHash = digest.map { String(format: "%02x", $0) }.joined()
    }
}

enum TimestampFormatter {
    static let iso8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        return formatter
    }()
}

enum TextNormalizer {
    static func normalize(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s*\n\s*"#, with: "\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
