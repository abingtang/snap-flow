import CryptoKit
import Foundation

/// 语义化版本 `MAJOR.MINOR.PATCH`。忽略前导 `v` 与 `-` 后的预发布后缀。
struct AppSemanticVersion: Comparable, Equatable, Sendable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    init?(string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var core = trimmed
        if core.first == "v" || core.first == "V" {
            core.removeFirst()
        }
        if let dash = core.firstIndex(of: "-") {
            core = String(core[..<dash])
        }

        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard (1...3).contains(parts.count) else { return nil }
        guard let major = Int(parts[0]) else { return nil }
        let minor = parts.count > 1 ? Int(parts[1]) : 0
        let patch = parts.count > 2 ? Int(parts[2]) : 0
        guard let minor, let patch else { return nil }

        self.major = major
        self.minor = minor
        self.patch = patch
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    var description: String { "\(major).\(minor).\(patch)" }
}

/// 服务器 `latest.json` 清单。未知字段忽略。
struct AppUpdateManifest: Equatable, Sendable {
    var version: String
    var build: String?
    var minOS: String?
    var publishedAt: String?
    var notes: String?
    var notesURL: URL?
    var downloadURL: URL
    var sha256: String?
    var mandatory: Bool
}

enum AppUpdateEvaluation: Equatable, Sendable {
    case upToDate(latest: String)
    case available(AppUpdateManifest)
}

enum AppUpdateCheckError: Error, Equatable, Sendable {
    case invalidResponse
    case invalidManifest
    case invalidCurrentVersion
    case downloadFailed
    case checksumMismatch
    case cancelled
    case installNotWritable
    case installPackageUnreadable
    case installHelperFailed
    case installFailed
}

enum AppUpdateManifestParser {
    static func parse(data: Data, contentType: String?) throws -> AppUpdateManifest {
        if looksLikeHTML(data, contentType: contentType) {
            throw AppUpdateCheckError.invalidResponse
        }
        do {
            return try JSONDecoder().decode(AppUpdateManifest.self, from: data)
        } catch let error as AppUpdateCheckError {
            throw error
        } catch {
            throw AppUpdateCheckError.invalidManifest
        }
    }

    private static func looksLikeHTML(_ data: Data, contentType: String?) -> Bool {
        if let contentType, contentType.lowercased().contains("text/html") {
            return true
        }
        let prefix = String(data: data.prefix(80), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        return prefix.hasPrefix("<!doctype") || prefix.hasPrefix("<html")
    }
}

enum AppUpdateEvaluator {
    static func evaluate(
        currentVersion: String,
        manifest: AppUpdateManifest
    ) throws -> AppUpdateEvaluation {
        guard let current = AppSemanticVersion(string: currentVersion) else {
            throw AppUpdateCheckError.invalidCurrentVersion
        }
        guard let latest = AppSemanticVersion(string: manifest.version) else {
            throw AppUpdateCheckError.invalidManifest
        }
        if current < latest {
            return .available(manifest)
        }
        return .upToDate(latest: latest.description)
    }
}

struct AppUpdateChecker: Sendable {
    static let defaultFeedURL = URL(string: "https://zeycode.cn/snapflow/downloads/latest.json")!

    var feedURL: URL
    var session: URLSession
    var timeout: TimeInterval

    init(
        feedURL: URL = AppUpdateChecker.defaultFeedURL,
        session: URLSession = .shared,
        timeout: TimeInterval = 10
    ) {
        self.feedURL = feedURL
        self.session = session
        self.timeout = timeout
    }

    func fetchManifest() async throws -> AppUpdateManifest {
        var request = URLRequest(
            url: feedURL,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: timeout
        )
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AppUpdateCheckError.invalidResponse
        }

        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw AppUpdateCheckError.invalidResponse
        }
        return try AppUpdateManifestParser.parse(
            data: data,
            contentType: http.value(forHTTPHeaderField: "Content-Type")
        )
    }

    func check(currentVersion: String) async throws -> AppUpdateEvaluation {
        let manifest = try await fetchManifest()
        return try AppUpdateEvaluator.evaluate(currentVersion: currentVersion, manifest: manifest)
    }

    /// 把安装包下到「下载」文件夹，有 `sha256` 时校验，不打开浏览器。
    func downloadInstaller(
        from manifest: AppUpdateManifest,
        onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> URL {
        var request = URLRequest(
            url: manifest.downloadURL,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 120
        )
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")

        try Self.throwIfCancelled()

        let tempURL: URL
        let http: HTTPURLResponse
        do {
            (tempURL, http) = try await AppUpdateDownloader.downloadFile(request: request, onProgress: onProgress)
        } catch let error as AppUpdateCheckError {
            throw error
        } catch is CancellationError {
            throw AppUpdateCheckError.cancelled
        } catch {
            throw AppUpdateCheckError.downloadFailed
        }

        try Self.throwIfCancelled(removing: tempURL)

        guard (200...299).contains(http.statusCode) else {
            try? FileManager.default.removeItem(at: tempURL)
            throw AppUpdateCheckError.downloadFailed
        }
        let contentType = http.value(forHTTPHeaderField: "Content-Type")
        if let contentType, contentType.lowercased().contains("text/html") {
            try? FileManager.default.removeItem(at: tempURL)
            throw AppUpdateCheckError.downloadFailed
        }

        let dest: URL
        do {
            dest = try AppUpdateInstaller.destination(
                named: AppUpdateInstaller.suggestedFileName(
                    version: manifest.version,
                    downloadURL: manifest.downloadURL
                )
            )
            let fm = FileManager.default
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            do {
                try fm.moveItem(at: tempURL, to: dest)
            } catch {
                try fm.copyItem(at: tempURL, to: dest)
                try? fm.removeItem(at: tempURL)
            }
        } catch let error as AppUpdateCheckError {
            throw error
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw AppUpdateCheckError.downloadFailed
        }

        try Self.throwIfCancelled(removing: dest)

        if let expected = manifest.sha256 {
            do {
                try AppUpdateInstaller.verifySHA256(fileURL: dest, expected: expected)
            } catch let error as AppUpdateCheckError {
                throw error
            } catch {
                throw AppUpdateCheckError.downloadFailed
            }
        }

        try Self.throwIfCancelled(removing: dest)
        return dest
    }

    private static func throwIfCancelled(removing fileURL: URL? = nil) throws {
        guard Task.isCancelled else { return }
        if let fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
        throw AppUpdateCheckError.cancelled
    }
}

enum AppUpdateDownloader {
    static func downloadFile(
        request: URLRequest,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> (URL, HTTPURLResponse) {
        let state = DownloadState(onProgress: onProgress)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.start(request: request, continuation: continuation)
            }
        } onCancel: {
            state.cancel()
        }
    }
}

private final class DownloadState: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    let onProgress: @Sendable (Double) -> Void
    var continuation: CheckedContinuation<(URL, HTTPURLResponse), Error>?
    var session: URLSession?
    var task: URLSessionDownloadTask?
    var copiedURL: URL?
    var copyFailed = false
    var cancelled = false
    var lastReportedPercent = -1

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func start(
        request: URLRequest,
        continuation: CheckedContinuation<(URL, HTTPURLResponse), Error>
    ) {
        lock.lock()
        if cancelled {
            lock.unlock()
            continuation.resume(throwing: AppUpdateCheckError.cancelled)
            return
        }
        self.continuation = continuation
        let session = URLSession(
            configuration: .ephemeral,
            delegate: self,
            delegateQueue: nil
        )
        self.session = session
        let task = session.downloadTask(with: request)
        self.task = task
        lock.unlock()
        task.resume()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let task = self.task
        lock.unlock()
        task?.cancel()
    }

    private func finish(_ result: Result<(URL, HTTPURLResponse), Error>) {
        lock.lock()
        guard let continuation else {
            lock.unlock()
            return
        }
        self.continuation = nil
        let session = self.session
        self.session = nil
        self.task = nil
        let copied = copiedURL
        copiedURL = nil
        lock.unlock()

        session?.finishTasksAndInvalidate()
        if case .failure = result, let copied {
            try? FileManager.default.removeItem(at: copied)
        }
        continuation.resume(with: result)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        lock.lock()
        let isCancelled = cancelled
        lock.unlock()
        guard !isCancelled, totalBytesExpectedToWrite > 0 else { return }
        let fraction = min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        let percent = Int((fraction * 100).rounded(.down))
        guard percent != lastReportedPercent else { return }
        lastReportedPercent = percent
        onProgress(fraction)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        lock.lock()
        let isCancelled = cancelled
        lock.unlock()
        if isCancelled { return }

        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapFlow-dl-\(UUID().uuidString)")
        do {
            try FileManager.default.copyItem(at: location, to: dest)
            lock.lock()
            copiedURL = dest
            lock.unlock()
        } catch {
            lock.lock()
            copyFailed = true
            lock.unlock()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let isCancelled = cancelled
        let copyFailed = self.copyFailed
        let copiedURL = self.copiedURL
        lock.unlock()

        if isCancelled || Self.isCancellation(error) {
            finish(.failure(AppUpdateCheckError.cancelled))
            return
        }
        if error != nil || copyFailed {
            finish(.failure(AppUpdateCheckError.downloadFailed))
            return
        }
        guard let copiedURL, let http = task.response as? HTTPURLResponse else {
            finish(.failure(AppUpdateCheckError.downloadFailed))
            return
        }
        onProgress(1)
        finish(.success((copiedURL, http)))
    }

    private static func isCancellation(_ error: Error?) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }
}

enum AppUpdateInstaller {
    static func suggestedFileName(version: String, downloadURL: URL) -> String {
        let ext = downloadURL.pathExtension.lowercased()
        let suffix = (ext == "zip" || ext == "dmg") ? ext : "dmg"
        return "SnapFlow-\(version)-arm64.\(suffix)"
    }

    static func destination(named fileName: String) throws -> URL {
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            throw AppUpdateCheckError.downloadFailed
        }
        return downloads.appendingPathComponent(fileName)
    }

    static func verifySHA256(fileURL: URL, expected: String) throws {
        let expectedHex = expected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !expectedHex.isEmpty else { return }
        let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if actual != expectedHex {
            throw AppUpdateCheckError.checksumMismatch
        }
    }

    static let applicationsAppURL = URL(fileURLWithPath: "/Applications/SnapFlow.app")
    static let expectedBundleID = "app.snapflow.mac"

    static func mountPoint(fromAttachPlist data: Data) throws -> String {
        guard let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]]
        else {
            throw AppUpdateCheckError.installPackageUnreadable
        }
        for entity in entities {
            if let point = entity["mount-point"] as? String, !point.isEmpty {
                return point
            }
        }
        throw AppUpdateCheckError.installPackageUnreadable
    }

    /// 目标已存在则检查 App 是否可写，否则检查「应用程序」目录是否可写。
    static func canReplaceApp(at destination: URL) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            return fm.isWritableFile(atPath: destination.path)
        }
        return fm.isWritableFile(atPath: destination.deletingLastPathComponent().path)
    }

    static func isSnapFlowApp(at url: URL) -> Bool {
        let plistURL = url.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let info = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let bundleID = info["CFBundleIdentifier"] as? String
        else {
            return false
        }
        return bundleID == expectedBundleID
    }

    static func findSnapFlowApp(in root: URL) -> URL? {
        let direct = root.appendingPathComponent("SnapFlow.app")
        if isSnapFlowApp(at: direct) { return direct }
        let items = (try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        for item in items {
            if item.lastPathComponent == "SnapFlow.app", isSnapFlowApp(at: item) {
                return item
            }
            let isDirectory = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDirectory, item.pathExtension != "app" {
                let nested = item.appendingPathComponent("SnapFlow.app")
                if isSnapFlowApp(at: nested) { return nested }
            }
        }
        return nil
    }

    /// 从 DMG/ZIP 取出 App，退出当前进程后替换 `/Applications/SnapFlow.app` 并删除安装包。
    static func beginReplaceAndRelaunch(packageURL: URL) throws {
        guard canReplaceApp(at: applicationsAppURL) else {
            throw AppUpdateCheckError.installNotWritable
        }
        let staged = try stagedApp(fromPackage: packageURL)
        try launchReplaceHelper(
            sourceApp: staged,
            destinationApp: applicationsAppURL,
            packageURL: packageURL,
            pid: ProcessInfo.processInfo.processIdentifier
        )
    }

    static func stagedApp(fromPackage packageURL: URL) throws -> URL {
        let ext = packageURL.pathExtension.lowercased()
        guard ext == "dmg" || ext == "zip" else {
            throw AppUpdateCheckError.installPackageUnreadable
        }
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapFlow-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let staged = work.appendingPathComponent("SnapFlow.app")

        if ext == "dmg" {
            let plist = try run(
                "/usr/bin/hdiutil",
                ["attach", "-nobrowse", "-readonly", "-plist", packageURL.path],
                error: .installPackageUnreadable
            )
            let mount = try mountPoint(fromAttachPlist: plist)
            defer { _ = try? run("/usr/bin/hdiutil", ["detach", mount, "-force"]) }
            guard let app = findSnapFlowApp(in: URL(fileURLWithPath: mount)) else {
                throw AppUpdateCheckError.installPackageUnreadable
            }
            try run("/usr/bin/ditto", [app.path, staged.path], error: .installPackageUnreadable)
            return staged
        }

        try run("/usr/bin/ditto", ["-x", "-k", packageURL.path, work.path], error: .installPackageUnreadable)
        guard let app = findSnapFlowApp(in: work) else {
            throw AppUpdateCheckError.installPackageUnreadable
        }
        if app.standardizedFileURL != staged.standardizedFileURL {
            try run("/usr/bin/ditto", [app.path, staged.path], error: .installPackageUnreadable)
        }
        return staged
    }

    private static func launchReplaceHelper(
        sourceApp: URL,
        destinationApp: URL,
        packageURL: URL,
        pid: Int32
    ) throws {
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapFlow-relaunch-\(UUID().uuidString).sh")
        let script = """
        #!/bin/bash
        trap '' HUP
        set -u
        pid=$1
        src=$2
        dest=$3
        pkg=$4
        i=0
        while /bin/kill -0 "$pid" 2>/dev/null; do
          /bin/sleep 0.2
          i=$((i + 1))
          if [ "$i" -gt 150 ]; then
            break
          fi
        done
        /bin/sleep 0.4
        tmp="${dest}.updating"
        /bin/rm -rf "$tmp"
        if ! /usr/bin/ditto "$src" "$tmp"; then
          /usr/bin/open "$pkg" >/dev/null 2>&1 || true
          exit 1
        fi
        /usr/bin/xattr -dr com.apple.quarantine "$tmp" >/dev/null 2>&1 || true
        /bin/rm -rf "$dest"
        if ! /bin/mv "$tmp" "$dest"; then
          /usr/bin/open "$pkg" >/dev/null 2>&1 || true
          exit 1
        fi
        /bin/rm -rf "$src"
        /bin/rm -f "$pkg"
        /usr/bin/open "$dest"
        /bin/rm -f "$0"
        """
        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        } catch {
            throw AppUpdateCheckError.installHelperFailed
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        // nohup 后台启动，避免 NSApplication.terminate 时把安装脚本一并杀掉。
        process.arguments = [
            "-c",
            "trap '' HUP; exec /usr/bin/nohup /bin/bash \"$1\" \"$2\" \"$3\" \"$4\" \"$5\" </dev/null >/dev/null 2>&1 &",
            "snapflow-relaunch",
            scriptURL.path,
            String(pid),
            sourceApp.path,
            destinationApp.path,
            packageURL.path,
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw AppUpdateCheckError.installHelperFailed
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw AppUpdateCheckError.installHelperFailed
        }
    }

    @discardableResult
    static func run(
        _ executable: String,
        _ arguments: [String],
        error: AppUpdateCheckError = .installFailed
    ) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            throw error
        }
        process.waitUntilExit()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0 else {
            throw error
        }
        return data
    }
}

extension AppUpdateManifest: Decodable {
    enum CodingKeys: String, CodingKey {
        case version
        case build
        case minOS
        case publishedAt
        case notes
        case notesURL
        case downloadURL
        case sha256
        case mandatory
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(String.self, forKey: .version)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard AppSemanticVersion(string: version) != nil else {
            throw AppUpdateCheckError.invalidManifest
        }
        self.version = version
        build = try Self.trim(container.decodeIfPresent(String.self, forKey: .build))
        minOS = try Self.trim(container.decodeIfPresent(String.self, forKey: .minOS))
        publishedAt = try Self.trim(container.decodeIfPresent(String.self, forKey: .publishedAt))
        notes = try Self.trim(container.decodeIfPresent(String.self, forKey: .notes))
        notesURL = try Self.optionalHTTPSURL(container.decodeIfPresent(String.self, forKey: .notesURL))
        guard let downloadURL = try Self.httpsURL(container.decode(String.self, forKey: .downloadURL)) else {
            throw AppUpdateCheckError.invalidManifest
        }
        self.downloadURL = downloadURL
        sha256 = try Self.trim(container.decodeIfPresent(String.self, forKey: .sha256))
        mandatory = try container.decodeIfPresent(Bool.self, forKey: .mandatory) ?? false
    }

    private static func trim(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func httpsURL(_ raw: String) -> URL? {
        guard let trimmed = trim(raw),
              let url = URL(string: trimmed),
              url.scheme?.lowercased() == "https"
        else { return nil }
        return url
    }

    private static func optionalHTTPSURL(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        return httpsURL(raw)
    }
}
