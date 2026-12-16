import Foundation
import Observation

struct CatalogSnapshot: Codable, Sendable {
    var movies: [Vod] = []
    var series: [Vod] = []
    var channels: [Channel] = []
    var movieCategories: [Category] = []
    var seriesCategories: [Category] = []
    var liveCategories: [Category] = []
}

actor CatalogDisk {
    static let shared = CatalogDisk()
    private func location(_ id: String) -> URL {
        URL.cachesDirectory.appendingPathComponent("gpt-catalog", isDirectory: true)
            .appendingPathComponent(id + ".json")
    }
    func read(_ id: String) -> CatalogSnapshot? {
        guard let data = try? Data(contentsOf: location(id)) else { return nil }
        return try? JSONDecoder().decode(CatalogSnapshot.self, from: data)
    }
    func write(_ value: CatalogSnapshot, id: String) throws {
        let file = location(id)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

@MainActor @Observable
final class LibraryStore {
    private(set) var account: Account?
    private(set) var catalog = CatalogSnapshot()
    private(set) var loading = false
    private(set) var connecting = false
    private(set) var error: String?
    private(set) var phase = ""
    private(set) var favorites: Set<String> = []
    private(set) var history: [ResumeEntry] = []
    private(set) var catalogRevision = UUID()
    @ObservationIgnored private(set) var api: Xtream?
    @ObservationIgnored private var generation = UUID()

    init() {
        account = CredentialVault.load()
        if let account { api = Xtream(account); loadFavorites(account.id) }
    }

    func signIn(server: String, user: String, password: String) async {
        guard !connecting else { return }
        error = nil
        let servers = ServerCodes.resolve(server).filter {
            guard let url = URL(string: $0), let host = url.host, !host.isEmpty else { return false }
            return ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.user == nil && url.password == nil
        }
        guard let first = servers.first, !user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !password.isEmpty else {
            error = String(localized: "Enter a valid server, username and password."); return
        }
        connecting = true
        defer { connecting = false }
        var next = Account(name: user, server: first, username: user, password: password, alts: Array(servers.dropFirst()))
        let client = Xtream(next)
        do {
            _ = try await client.login()
            next.server = client.base
            next.alts = servers.filter { $0 != client.base }
            try CredentialVault.save(next)
            generation = UUID()
            api = client; account = next; catalog = CatalogSnapshot()
            loadFavorites(next.id)
        } catch {
            self.error = String(localized: "Sign-in failed. Check your subscription or server connection.")
        }
    }

    func restoreCatalog() async {
        guard let account else { return }
        let token = generation
        if let cached = await CatalogDisk.shared.read(account.id), token == generation {
            catalog = cached; catalogRevision = UUID()
        } else if token == generation {
            await refresh()
        }
    }

    func refresh() async {
        guard let api, let account, !loading else { return }
        let token = generation
        loading = true; error = nil
        defer { if generation == token { loading = false; phase = "" } }
        do {
            // Serial requests: no speculative media requests, no per-keystroke networking.
            var next = CatalogSnapshot()
            phase = String(localized: "Live TV")
            next.liveCategories = try await api.liveCategories()
            next.channels = try await api.liveStreams()
            try Task.checkCancellation()
            guard generation == token else { return }
            phase = String(localized: "Movies")
            next.movieCategories = try await api.vodCategories(series: false)
            next.movies = try await api.movies().sorted { $0.added > $1.added }
            try Task.checkCancellation()
            guard generation == token else { return }
            phase = String(localized: "Series")
            next.seriesCategories = try await api.vodCategories(series: true)
            next.series = try await api.series().sorted { $0.added > $1.added }
            try Task.checkCancellation()
            guard generation == token else { return }
            catalog = next; catalogRevision = UUID()
            try await CatalogDisk.shared.write(next, id: account.id)
        } catch {
            if token == generation && !Task.isCancelled {
                self.error = String(localized: "Library refresh failed. Your previous library is preserved.")
            }
        }
    }

    func signOut() {
        guard !loading, !connecting else { return }
        generation = UUID(); CredentialVault.clear()
        account = nil; api = nil; catalog = CatalogSnapshot(); catalogRevision = UUID(); favorites = []; history = []; error = nil
    }

    static func key(_ vod: Vod) -> String { (vod.isSeries ? "series:" : "movie:") + vod.id }
    func toggle(_ vod: Vod) {
        let k = Self.key(vod)
        if favorites.contains(k) { favorites.remove(k) } else { favorites.insert(k) }
        if let account { UserDefaults.standard.set(Array(favorites), forKey: "favs:\(account.id)") }
    }
    func isFavorite(_ vod: Vod) -> Bool { favorites.contains(Self.key(vod)) }
    private func loadFavorites(_ id: String) {
        favorites = Set(UserDefaults.standard.stringArray(forKey: "favs:\(id)") ?? [])
        history = (try? JSONDecoder().decode([ResumeEntry].self, from: UserDefaults.standard.data(forKey: "gpt-history:\(id)") ?? Data())) ?? []
    }
    func exportBackup() throws -> Data {
        let backup = HistoryBackup(version: 2, created: Date(), account: account?.name ?? "",
                                   history: history.map(\.legacy), favs: Array(favorites))
        return try JSONEncoder().encode(backup)
    }

    func restoreBackup(_ data: Data) throws -> Int {
        guard let account else { return 0 }
        let backup = try JSONDecoder().decode(HistoryBackup.self, from: data)
        var merged: [String: ResumeEntry] = [:]
        for item in history { merged[item.key] = item }
        for item in backup.history where item.type == "movie" || item.type == "episode" {
            let incoming = ResumeEntry(legacy: item)
            if merged[item.key].map({ $0.updated >= incoming.updated }) != true { merged[item.key] = incoming }
        }
        history = Array(merged.values.sorted { $0.updated > $1.updated }.prefix(500))
        favorites.formUnion(backup.favs ?? [])
        persistHistory(account.id)
        UserDefaults.standard.set(Array(favorites), forKey: "favs:\(account.id)")
        return backup.history.count
    }

    func record(_ request: PlayRequest, position: Double, duration: Double) {
        guard let account, request.type != "live", position.isFinite, position >= 1 else { return }
        let entry = ResumeEntry(request: request, position: position, duration: duration)
        history.removeAll { $0.key == entry.key }
        history.insert(entry, at: 0)
        if history.count > 500 { history = Array(history.prefix(500)) }
        persistHistory(account.id)
    }
    func removeHistory(_ entry: ResumeEntry) {
        history.removeAll { $0.key == entry.key }
        if let account { persistHistory(account.id) }
    }
    private func persistHistory(_ id: String) {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: "gpt-history:\(id)")
        }
    }
    func resumePoint(_ key: String) -> Double {
        history.first { $0.key == key && !$0.finished }?.position ?? 0
    }
}
