import AppKit
import ApplicationServices
import Foundation

private func accessibilityObserverCallback(
    observer: AXObserver,
    element: AXUIElement,
    notification: CFString,
    refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    let collector = Unmanaged<Collector>.fromOpaque(refcon).takeUnretainedValue()
    collector.accessibilityEvent(notification as String)
}

final class Collector {
    private let configuration: Configuration
    private let database: MessageDatabase
    private let markdownWriter: MarkdownWriter?
    private let extractor: MessageExtractor
    private let reader = AccessibilityReader()

    private var runningApplication: NSRunningApplication?
    private var applicationElement: AXUIElement?
    private var observer: AXObserver?
    private var pollTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var scanScheduled = false
    private var isScanning = false

    init(configuration: Configuration) throws {
        self.configuration = configuration
        database = try MessageDatabase(
            path: configuration.databasePath,
            bundleID: configuration.bundleID
        )
        markdownWriter = configuration.writeMarkdown
            ? try MarkdownWriter(directoryPath: configuration.markdownDirectory)
            : nil
        extractor = try MessageExtractor(
            minimumContentLength: configuration.minimumContentLength,
            includePattern: configuration.includePattern
        )
    }

    func run() {
        if database.repairedLegacyRows > 0 {
            log("已使用原始文本修复 \(database.repairedLegacyRows) 条旧记录。")
        }
        backfillMarkdownFromDatabase()

        guard checkAccessibilityPermission() else {
            fputs("""
                未获得“辅助功能”权限。
                请打开：系统设置 → 隐私与安全性 → 辅助功能
                把当前终端或 cls-collector 加入并启用，然后重新运行。

                """, stderr)
            Foundation.exit(2)
        }

        if configuration.runOnce || configuration.dumpTree {
            guard attachToRunningApplication() else {
                fputs("财联社当前没有运行，请先打开财联社。\n", stderr)
                Foundation.exit(3)
            }
            scan(reason: configuration.dumpTree ? "dump-tree" : "once")
            return
        }

        observeWorkspace()
        _ = attachToRunningApplication()

        pollTimer = Timer.scheduledTimer(
            withTimeInterval: configuration.pollInterval,
            repeats: true
        ) { [weak self] _ in
            self?.poll()
        }

        log("采集器已启动；数据库：\(configuration.databasePath)")
        if configuration.writeMarkdown {
            log("Markdown：\(configuration.markdownDirectory)")
        }
        log("等待财联社启动或产生新电报。按 Control-C 停止。")
        RunLoop.main.run()
    }

    private func backfillMarkdownFromDatabase() {
        guard let markdownWriter else { return }
        do {
            let records = try database.allRecords()
            var exported = 0
            for record in records {
                if try markdownWriter.write(record) {
                    exported += 1
                }
            }
            if exported > 0 {
                log("已从 SQLite 回填 \(exported) 条历史记录到 Markdown。")
            }
        } catch {
            fputs("历史记录回填 Markdown 失败：\(error.localizedDescription)\n", stderr)
        }
    }

    func accessibilityEvent(_ notification: String) {
        log("收到辅助功能事件：\(notification)", verboseOnly: true)
        scheduleScan(reason: notification)
    }

    private func checkAccessibilityPermission() -> Bool {
        if configuration.promptForAccessibility {
            let options = [
                kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
            ] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        }
        return AXIsProcessTrusted()
    }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            center.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let app = notification.userInfo?[
                    NSWorkspace.applicationUserInfoKey
                ] as? NSRunningApplication,
                app.bundleIdentifier == self?.configuration.bundleID else {
                    return
                }
                self?.attach(to: app)
            }
        )
        workspaceObservers.append(
            center.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let app = notification.userInfo?[
                    NSWorkspace.applicationUserInfoKey
                ] as? NSRunningApplication,
                app.bundleIdentifier == self?.configuration.bundleID else {
                    return
                }
                self?.detach()
                self?.log("财联社已退出，继续等待下次启动。")
            }
        )
    }

    @discardableResult
    private func attachToRunningApplication() -> Bool {
        guard let app = NSRunningApplication.runningApplications(
            withBundleIdentifier: configuration.bundleID
        ).first else {
            log("财联社尚未运行。", verboseOnly: true)
            return false
        }
        attach(to: app)
        return true
    }

    private func attach(to app: NSRunningApplication) {
        if runningApplication?.processIdentifier == app.processIdentifier,
           applicationElement != nil {
            return
        }

        detach()
        runningApplication = app
        let element = AXUIElementCreateApplication(app.processIdentifier)
        applicationElement = element
        installObserver(pid: app.processIdentifier, application: element)
        log("已连接财联社（PID \(app.processIdentifier)）。")
        scheduleScan(reason: "attached")
    }

    private func detach() {
        if let observer {
            CFRunLoopRemoveSource(
                CFRunLoopGetMain(),
                AXObserverGetRunLoopSource(observer),
                .defaultMode
            )
        }
        observer = nil
        applicationElement = nil
        runningApplication = nil
    }

    private func installObserver(pid: pid_t, application: AXUIElement) {
        var newObserver: AXObserver?
        let result = AXObserverCreate(
            pid,
            accessibilityObserverCallback,
            &newObserver
        )
        guard result == .success, let newObserver else {
            log("无法注册事件监听（\(result.rawValue)），将使用定时扫描。")
            return
        }

        observer = newObserver
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        let notifications = [
            kAXWindowCreatedNotification as String,
            kAXFocusedWindowChangedNotification as String,
            kAXValueChangedNotification as String,
            kAXSelectedChildrenChangedNotification as String,
            "AXChildrenChanged",
            "AXLayoutChanged"
        ]
        for notification in notifications {
            let error = AXObserverAddNotification(
                newObserver,
                application,
                notification as CFString,
                pointer
            )
            if error != .success && error != .notificationAlreadyRegistered {
                log(
                    "事件 \(notification) 注册失败：\(error.rawValue)",
                    verboseOnly: true
                )
            }
        }

        CFRunLoopAddSource(
            CFRunLoopGetMain(),
            AXObserverGetRunLoopSource(newObserver),
            .defaultMode
        )
    }

    private func poll() {
        if runningApplication?.isTerminated != false {
            _ = attachToRunningApplication()
        }
        scheduleScan(reason: "poll")
    }

    private func scheduleScan(reason: String) {
        guard applicationElement != nil, !scanScheduled else { return }
        scanScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.scanScheduled = false
            self?.scan(reason: reason)
        }
    }

    private func scan(reason: String) {
        guard !isScanning, let applicationElement else { return }
        isScanning = true
        defer { isScanning = false }

        let snapshot = reader.snapshot(application: applicationElement)
        log(
            "扫描完成：\(reader.lastNodeCount) 个界面节点（\(reason)）",
            verboseOnly: true
        )

        if configuration.dumpTree {
            print(reader.dump(snapshot))
            return
        }

        let candidates = extractor.extract(from: snapshot)
        var insertedIntoDatabase = 0
        var writtenToMarkdown = 0
        for candidate in candidates {
            let record = CapturedMessageRecord(
                candidate: candidate,
                bundleID: configuration.bundleID
            )
            var isNew = false
            do {
                if try database.insert(record) {
                    insertedIntoDatabase += 1
                    isNew = true
                }
            } catch {
                fputs("写入数据库失败：\(error.localizedDescription)\n", stderr)
            }
            do {
                if try markdownWriter?.write(record) == true {
                    writtenToMarkdown += 1
                    isNew = true
                }
            } catch {
                fputs("写入 Markdown 失败：\(error.localizedDescription)\n", stderr)
            }
            if isNew {
                printMessage(candidate)
            }
        }
        if insertedIntoDatabase > 0 || writtenToMarkdown > 0 {
            log(
                "本次新增：SQLite \(insertedIntoDatabase) 条，Markdown \(writtenToMarkdown) 条。"
            )
        } else {
            log("本次没有新记录。", verboseOnly: true)
        }
    }

    private func printMessage(_ candidate: MessageCandidate) {
        let prefix = candidate.displayedTime.map { "[\($0)] " } ?? ""
        let oneLine = candidate.content.replacingOccurrences(of: "\n", with: " ")
        print("新增：\(prefix)\(oneLine)")
        fflush(stdout)
    }

    private func log(_ message: String, verboseOnly: Bool = false) {
        guard !verboseOnly || configuration.verbose else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        print("[\(formatter.string(from: Date()))] \(message)")
        fflush(stdout)
    }
}
