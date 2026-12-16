import Foundation
import Observation
import CryptoKit

// Existing URROX worker v1 contract. Do not change the deployed backend.
struct SyncFavorite: Codable {
    var on: Bool
    var ts: Int64
}

struct SyncHistory: Codable {
    var key: String
    var type: String
    var title: String
    var sub: String
    var image: String
    var url: String
    var seriesId: String
    var pos: Double
    var dur: Double
    var ts: Int64
    var season: Int
    var ep: Int
    var format: String?

    init(_ entry: ResumeEntry) {
        key = entry.key; type = entry.type; title = entry.title; sub = entry.subtitle
        // Only public TMDB artwork is exported. Never export media URLs with IPTV credentials.
        image = URL(string: entry.artwork)?.host == "image.tmdb.org" ? entry.artwork : ""
        url = ""; seriesId = entry.seriesID; pos = entry.position; dur = entry.duration
        ts = LibrarySync.milliseconds(entry.updated)
        season = entry.season; ep = entry.episode; format = entry.format
    }

    private enum CodingKeys: String, CodingKey {
        case key, type, title, sub, image, url, seriesId, pos, dur, ts, season, ep, format
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        sub = try c.decodeIfPresent(String.self, forKey: .sub) ?? ""
        image = try c.decodeIfPresent(String.self, forKey: .image) ?? ""
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        seriesId = try c.decodeIfPresent(String.self, forKey: .seriesId) ?? ""
        pos = try c.decodeIfPresent(Double.self, forKey: .pos) ?? 0
        dur = try c.decodeIfPresent(Double.self, forKey: .dur) ?? 0
        ts = try c.decodeIfPresent(Int64.self, forKey: .ts) ?? 0
        season = try c.decodeIfPresent(Int.self, forKey: .season) ?? 0
        ep = try c.decodeIfPresent(Int.self, forKey: .ep) ?? 0
        format = try c.decodeIfPresent(String.self, forKey: .format)
    }

    func entry() -> ResumeEntry {
        let legacy = HistoryItem(key: key, type: type, title: title, sub: sub, image: image,
            url: "", seriesId: seriesId, pos: pos, dur: dur,
            ts: Date(timeIntervalSince1970: Double(ts) / 1000), season: season, epNum: ep)
        let inferred = format ?? URL(string: url)?.pathExtension
        return ResumeEntry(legacy: legacy, formatHint: inferred)
    }
}
struct SyncPayload: Codable {
    var history: [SyncHistory]
    var favs: [String: SyncFavorite]
    var removed: [String: Int64]
}

@MainActor @Observable
final class LibrarySync {
    static let shared = LibrarySync()
    private(set) var busy = false
    private var preferenceRevision = 0
    private(set) var message: String?
    @ObservationIgnored private var pending: Task<Void, Never>?
    nonisolated static func milliseconds(_ date: Date = Date()) -> Int64 {
        let value = date.timeIntervalSince1970 * 1000
        guard value.isFinite, abs(value) < 1e16 else { return 0 }
        return Int64(value)
    }
    private static func endpoint(_ account: Account) -> URL? {
        // Match the legacy v3 identifier exactly across URROX clients.
        let raw = "v3|\(account.username.trimmingCharacters(in: .whitespaces).lowercased())|\(account.password)|URROX·sync·2026"
        let id = SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
        return URL(string: "https://urrox-sync.lf2nx3.workers.dev/v1/sync/" + id)
    }

    func enabled(for id: String?) -> Bool {
        _ = preferenceRevision
        guard let id else { return false }
        return UserDefaults.standard.bool(forKey: "gpt-sync:" + id)
    }
    func setEnabled(_ enabled: Bool, store: LibraryStore) {
        guard let id = store.account?.id else { return }
        UserDefaults.standard.set(enabled, forKey: "gpt-sync:" + id)
        preferenceRevision &+= 1
        if enabled { schedule(store) }
        else { pending?.cancel(); message = nil }
    }

    func schedule(_ store: LibraryStore) {
        guard enabled(for: store.account?.id), !store.mediaBusy else { return }
        let id = store.account?.id
        pending?.cancel()
        pending = Task { [weak self, weak store] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self, let store, store.account?.id == id, !Task.isCancelled else { return }
            await self.run(store)
        }
    }

    func run(_ store: LibraryStore) async {
        guard let account = store.account, enabled(for: account.id),
              !busy, !store.mediaBusy, let url = Self.endpoint(account) else { return }
        busy = true; message = nil
        defer { busy = false }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        do {
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.httpMethod = "PUT"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("urrox-sync-v1", forHTTPHeaderField: "X-URROX-Key")
            request.httpBody = try JSONEncoder().encode(store.syncPayload())
            guard (request.httpBody?.count ?? 0) <= 512 * 1024 else { throw SyncError.invalidResponse }
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw SyncError.invalidResponse
            }
            let payload = try JSONDecoder().decode(SyncPayload.self, from: data)
            guard !Task.isCancelled, store.account?.id == account.id, enabled(for: account.id) else { return }
            store.mergeSync(payload)
            message = String(localized: "Sync completed.")
        } catch {
            if !Task.isCancelled, store.account?.id == account.id {
                message = String(localized: "Could not sync. Your local data is preserved.")
            }
        }
    }
    private enum SyncError: Error { case invalidResponse }
}
