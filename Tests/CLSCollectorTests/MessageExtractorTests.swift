import XCTest
@testable import CLSCollector

final class MessageExtractorTests: XCTestCase {
    func testExtractsDeepestStructuredRows() throws {
        let row = AccessibilityNode(
            role: "AXGroup",
            texts: [],
            children: [
                AccessibilityNode(role: "AXStaticText", texts: ["14:31"], children: []),
                AccessibilityNode(
                    role: "AXStaticText",
                    texts: ["财联社7月23日电，示例电报正文。"],
                    children: []
                )
            ]
        )
        let root = AccessibilityNode(
            role: "AXApplication",
            texts: ["财联社"],
            children: [row]
        )

        let extractor = try MessageExtractor(
            minimumContentLength: 10,
            includePattern: nil
        )
        let messages = extractor.extract(from: root)

        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0].displayedTime, "14:31")
        XCTAssertEqual(messages[0].content, "财联社7月23日电，示例电报正文。")
        XCTAssertEqual(messages[0].extractionMethod, "structured_accessibility_row")
    }

    func testFallsBackToLeafText() throws {
        let root = AccessibilityNode(
            role: "AXApplication",
            texts: [],
            children: [
                AccessibilityNode(
                    role: "AXStaticText",
                    texts: ["14:31 财联社示例电报正文，长度足够。"],
                    children: []
                )
            ]
        )
        let extractor = try MessageExtractor(
            minimumContentLength: 10,
            includePattern: nil
        )

        let messages = extractor.extract(from: root)

        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0].displayedTime, "14:31")
        XCTAssertEqual(messages[0].content, "财联社示例电报正文，长度足够。")
    }

    func testDoesNotRemoveTimeMentionedInsideFallbackContent() throws {
        let text = "财联社7月23日电，航班于7:50起飞，预计10:20抵达。"
        let root = AccessibilityNode(
            role: "AXStaticText",
            texts: [text],
            children: []
        )
        let extractor = try MessageExtractor(
            minimumContentLength: 10,
            includePattern: nil
        )

        let message = try XCTUnwrap(extractor.extract(from: root).first)

        XCTAssertNil(message.displayedTime)
        XCTAssertNil(message.publishedAt)
        XCTAssertEqual(message.content, text)
    }

    func testIncludeRegexFiltersMessages() throws {
        let root = AccessibilityNode(
            role: "AXStaticText",
            texts: ["14:31 这是一条不包含目标词的长文本消息。"],
            children: []
        )
        let extractor = try MessageExtractor(
            minimumContentLength: 5,
            includePattern: "涨停|公告"
        )

        XCTAssertTrue(extractor.extract(from: root).isEmpty)
    }

    func testKeepsMonthAndDayInDisplayedTime() throws {
        let row = AccessibilityNode(
            role: "AXGroup",
            texts: [],
            children: [
                AccessibilityNode(
                    role: "AXStaticText",
                    texts: ["7月22日 14:31"],
                    children: []
                ),
                AccessibilityNode(
                    role: "AXStaticText",
                    texts: ["这是一条带有月日信息的示例电报正文。"],
                    children: []
                )
            ]
        )
        let extractor = try MessageExtractor(
            minimumContentLength: 10,
            includePattern: nil
        )

        let messages = extractor.extract(from: row)

        XCTAssertEqual(messages.first?.displayedTime, "7月22日 14:31")
        let components = Calendar.current.dateComponents(
            [.month, .day, .hour, .minute],
            from: try XCTUnwrap(messages.first?.publishedAt)
        )
        XCTAssertEqual(components.month, 7)
        XCTAssertEqual(components.day, 22)
        XCTAssertEqual(components.hour, 14)
        XCTAssertEqual(components.minute, 31)
    }

    func testMarkdownWriterUsesUnifiedFormatAndDoesNotDuplicate() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CLSCollectorTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let publishedAt = try XCTUnwrap(
            calendar.date(
                from: DateComponents(
                    year: 2026,
                    month: 7,
                    day: 23,
                    hour: 14,
                    minute: 31
                )
            )
        )
        let candidate = MessageCandidate(
            publishedAt: publishedAt,
            displayedTime: "14:31",
            content: "财联社7月23日电，这是一条格式验证消息。",
            rawText: "14:31\n财联社7月23日电，这是一条格式验证消息。",
            extractionMethod: "structured_accessibility_row"
        )
        let record = CapturedMessageRecord(
            candidate: candidate,
            bundleID: Configuration.defaultBundleID,
            capturedAt: publishedAt.addingTimeInterval(2)
        )
        let writer = try MarkdownWriter(
            directoryPath: directory.path,
            calendar: calendar
        )

        XCTAssertTrue(try writer.write(record))
        XCTAssertFalse(try writer.write(record))

        let output = try String(
            contentsOf: directory.appendingPathComponent("2026-07-23.md"),
            encoding: .utf8
        )
        XCTAssertTrue(output.contains("# 财联社电报 · 2026-07-23"))
        XCTAssertTrue(output.contains("## 14:31"))
        XCTAssertTrue(output.contains("- 来源：财联社"))
        XCTAssertTrue(output.contains("- 内容哈希：`\(record.contentHash)`"))
        XCTAssertTrue(output.contains("> 财联社7月23日电，这是一条格式验证消息。"))
        XCTAssertEqual(
            output.components(separatedBy: "<!-- cls-message:").count - 1,
            1
        )
    }
}
