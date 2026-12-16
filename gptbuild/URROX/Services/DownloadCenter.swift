import Foundation
import Observation

struct OfflineItem: Codable, Identifiable, Hashable {
    let id: UUID
    let accountID: String
    let entry: ResumeEntry
    let filename: String
    let bytes: Int64
    let created: Date

    var localURL: URL {
        DownloadCenter.directory.appendingPathComponent(filename)
    }

    func request(start: Double) -> PlayRequest {
        PlayRequest(url: localURL, key: entry.key, title: entry.title, sub: entry.subtitle,
                    type: entry.type, image: entry.artwork, seriesId: entry.seriesID,
                    season: entry.season, epNum: entry.episode, start: start)
    }
}

private final class DownloadProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let report: @Sendable (Int64, Int64) -> Void
    init(report: @escaping @Sendable (Int64, Int64) -> Void) { self.report = report }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        report(totalBytesWritten, totalBytesExpectedToWrite)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}

@MainActor @Observable
final class DownloadCenter {
    static let shared = DownloadCenter()
    nonisolated static var directory: URL { URL.documentsDirectory.appendingPathComponent("GPTOffline", isDirectory: true) }
    private(set) var items: [OfflineItem] = []
    private(set) var activeKey: String?
    private(set) var activeTitle = ""
    private(set) var written: Int64 = 0
    private(set) var expected: Int64 = 0
    private(set) var message: String?
    private(set) var cancelling = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var session: URLSession?
    @ObservationIgnored private var token = UUID()

    init() {
        if let data = try? Data(contentsOf: Self.directory.appendingPathComponent("index.json")),
           let saved = try? JSONDecoder().decode([OfflineItem].self, from: data) {
            items = saved.filter { FileManager.default.fileExists(atPath: $0.localURL.path) }
        }
    }
    var fraction: Double? {
        expected > 0 ? max(0, min(1, Double(written) / Double(expected))) : nil
    }
    func available(for account: String?) -> [OfflineItem] {
        items.filter { $0.accountID == account }
    }
    func item(key: String, account: String?) -> OfflineItem? {
        items.first { $0.accountID == account && $0.entry.key == key }
    }

    func start(_ request: PlayRequest, store: LibraryStore) {
        let formats: Set<String> = ["mp4", "mkv", "mov", "m4v", "avi", "webm", "ts"]
        let ext = request.url.pathExtension.lowercased()
        guard request.type != "live", !request.url.isFileURL, formats.contains(ext) else {
            message = String(localized: "This format cannot be downloaded as a single file.")
            return
        }
        guard let account = store.account, work == nil,
              item(key: request.key, account: account.id) == nil,
              ConnGate.streamIdle, !PersistentStream.rejected, store.beginMedia() else {
            message = String(localized: "Finish the current playback or download first.")
            return
        }
        let id = UUID()
        token = id; activeKey = request.key; activeTitle = request.title
        written = 0; expected = 0; cancelling = false; message = nil
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 1
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 24 * 3600
        config.httpAdditionalHeaders = ["User-Agent": "IPTVSmartersPro"]
        let client = URLSession(configuration: config)
        session = client
        let delegate = DownloadProgressDelegate { [weak self] w, e in
            Task { @MainActor in
                guard let self, self.token == id, self.activeKey != nil else { return }
                self.written = w; self.expected = e
            }
        }
        work = Task {
            defer {
                client.finishTasksAndInvalidate()
                session = nil; work = nil; activeKey = nil; cancelling = false
                store.endMedia()
            }
            do {
                let (temporary, response) = try await client.download(from: request.url, delegate: delegate)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    throw OfflineError.invalidResponse
                }
                let mime = (http.mimeType ?? "").lowercased()
                guard !mime.contains("html"), !mime.contains("json"), !mime.contains("mpegurl") else { throw OfflineError.invalidResponse }
                let bytes = (try FileManager.default.attributesOfItem(atPath: temporary.path)[.size] as? NSNumber)?.int64Value ?? 0
                guard bytes > 0 else { throw OfflineError.invalidResponse }
                if response.expectedContentLength > 0, bytes != response.expectedContentLength { throw OfflineError.invalidResponse }
                try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
                let filename = id.uuidString + "." + ext
                let output = Self.directory.appendingPathComponent(filename)
                try FileManager.default.moveItem(at: temporary, to: output)
                do {
                    try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: output.path)
                    let saved = OfflineItem(id: id, accountID: account.id,
                                            entry: ResumeEntry(request: request, position: 0, duration: 0),
                                            filename: filename, bytes: bytes, created: Date())
                    let updated = [saved] + items
                    try persist(updated)
                    items = updated
                } catch {
                    try? FileManager.default.removeItem(at: output)
                    throw error
                }
            } catch {
                if !Task.isCancelled { message = String(localized: "Download failed. No automatic retry was started.") }
            }
        }
    }

    func cancel() {
        guard work != nil, !cancelling else { return }
        cancelling = true
        // Keep the media lease until the async transfer actually returns.
        work?.cancel()
        session?.invalidateAndCancel()
    }

    func remove(_ item: OfflineItem, store: LibraryStore) {
        guard !store.mediaBusy, item.accountID == store.account?.id else { return }
        do {
            let remaining = items.filter { $0.id != item.id }
            try persist(remaining)
            items = remaining
            try FileManager.default.removeItem(at: item.localURL)
        } catch { message = String(localized: "Could not completely remove download.") }
    }

    private func persist(_ updated: [OfflineItem]) throws {
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: Self.directory.appendingPathComponent("index.json"),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    private enum OfflineError: Error { case invalidResponse }
}
