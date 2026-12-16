import SwiftUI

// User: came here to change one thing (refresh the lists, switch the engine, turn trailers off). Familiar iOS grouped list,
// grouped by intent: who I am → my library → my lists → playback → look & language.

struct SettingsScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage("appearance") private var appearance = "auto"
    @AppStorage("appLang") private var appLang = "auto"
    @AppStorage("enginePref") private var enginePref = "auto"
    @State private var langChanged = false
    @Bindable private var sync = SyncService.shared
    private let media = MediaCoordinator.shared
    private let guide = Guide.shared

    var body: some View {
        @Bindable var model = model
        List {
            Section("Accounts") {
                if let a = model.current {
                    NavigationLink(value: Route.accountDetails(a.id)) {
                        HStack(spacing: 12) {
                            AccountAvatar(name: a.name, size: 40)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(a.name).font(.body.weight(.semibold))
                                Text(a.shownUsername).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                NavigationLink(value: Route.accounts) { row("Manage Accounts", "person.2.fill", .blue) }
            }

            Section("Library") {
                NavigationLink(value: Route.downloads) { row("Downloads", "arrow.down.circle.fill", .blue) }
                NavigationLink(value: Route.history) { row("Watch History", "clock.arrow.circlepath", .orange) }
                NavigationLink(value: Route.favorites) { row("Favorites", "heart.fill", .pink) }
                NavigationLink(value: Route.backup) { row("Backup & Restore", "externaldrive.fill", .green) }
            }

            Section {
                Button { model.popupUpdate() } label: {
                    HStack {
                        row("Refresh Lists", "arrow.clockwise", .indigo)
                        Spacer()
                        if model.updating { ProgressView() }
                    }
                }
                .foregroundStyle(.primary)
                Picker(selection: $model.autoUpdateDays) {
                    Text("Off").tag(0)
                    Text("Daily").tag(1)
                    Text("Every 2 Days").tag(2)
                    Text("Every 3 Days").tag(3)
                    Text("Weekly").tag(7)
                    Text("Monthly").tag(30)
                } label: { row("Auto Refresh", "clock.arrow.2.circlepath", .indigo) }
                NavigationLink(value: Route.epgSources) {
                    HStack {
                        row("Program Guide Sources", "list.bullet.rectangle.fill", .teal)
                        Spacer()
                        Text("\(guide.urls.count)").foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Lists")
            } footer: {
                Text("Live TV, Movies and Series refresh in that order. Automatic refresh runs when you open the app after the interval has passed.")
            }

            Section {
                Toggle(isOn: $sync.on) { row("Sync History & Favorites", "arrow.triangle.2.circlepath", .cyan) }
                    .onChange(of: sync.on) { _, v in if v { Task { await sync.run() } } }
                Button { Task { await sync.run() } } label: {
                    HStack {
                        row("Sync Now", "arrow.clockwise", .cyan)
                        Spacer()
                        if sync.busy { ProgressView() }
                        else if sync.failed { Text("Sync failed").font(.footnote).foregroundStyle(Palette.live) }
                        else if let d = sync.lastSync { Text(d, style: .relative).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                .foregroundStyle(.primary)
                .disabled(sync.busy || sync.url.isEmpty || !sync.on)
            } header: {
                Text("Sync")
            } footer: {
                Text("Keeps history and favorites in step across your iPhone, iPad, Android and Windows devices signed in to the same account.")
            }

            Section("Playback") {
                Picker(selection: $enginePref) {
                    Text("Automatic").tag("auto")
                    Text(verbatim: "AVPlayer").tag("av")
                    Text(verbatim: "MPV").tag("mpv")
                } label: { row("Playback Engine", "play.rectangle.fill", .red) }
                Toggle(isOn: Binding(get: { media.heroTrailersEnabled }, set: { media.heroTrailersEnabled = $0 })) {
                    row("Play Trailers Automatically", "film.fill", .pink)
                }
                Toggle(isOn: Binding(get: { media.captionsOn }, set: { media.captionsOn = $0 })) {
                    row("Trailer Captions", "captions.bubble.fill", .indigo)
                }
            }

            Section("Appearance & Language") {
                Picker(selection: $appearance) {
                    Text("Automatic").tag("auto")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                } label: { row("Appearance", "circle.lefthalf.filled", .gray) }
                Picker(selection: $appLang) {
                    Text("Automatic").tag("auto")
                    Text(verbatim: "English").tag("en")
                    Text(verbatim: "العربية").tag("ar")
                } label: { row("Language", "globe", .blue) }
                .onChange(of: appLang) { _, v in AppLang.set(v); langChanged = true }
            }

            Section {
                LabeledContent("Version", value: Self.version)
            }
        }
        .navigationTitle("Settings")
        .alert("Reopen the app to change the language", isPresented: $langChanged) { Button("OK", role: .cancel) {} }
    }

    private func row(_ title: LocalizedStringKey, _ icon: String, _ color: Color) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(color.gradient, in: .rect(cornerRadius: 7, style: .continuous))
        }
    }

    static var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return b.isEmpty ? v : "\(v) (\(b))"
    }
}

/// Backup v2 JSON (shared with Android / Windows): export through the share sheet, import from Files, newest wins.
struct BackupScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage("backupWithAcc") private var withAccount = true
    @State private var exportURL: URL?
    @State private var pending: HistoryBackup?
    @State private var message: String?

    var body: some View {
        List {
            Section {
                LabeledContent("Watch History") { Text("\(model.history.count)").monospacedDigit() }
                LabeledContent("Favorites") { Text("\(model.favs.count)").monospacedDigit() }
                Toggle("Include Account Details", isOn: $withAccount)
            } footer: {
                Text("With account details, the backup also contains the server, username and password so you can restore everything from the sign-in screen. Keep that file private.")
            }
            Section {
                if let u = exportURL {
                    ShareLink(item: u) { Label("Export Backup…", systemImage: "square.and.arrow.up") }
                } else {
                    Label("Export Backup…", systemImage: "square.and.arrow.up").foregroundStyle(.secondary)
                }
                Button { FilePicker.pick { url in if let url { importFile(url) } } } label: {
                    Label("Import from File…", systemImage: "square.and.arrow.down")
                }
            } footer: {
                Text("Works with backups from URROX on iPhone, iPad, Android and Windows. Items already here are kept; the newest copy of each wins.")
            }
        }
        .navigationTitle("Backup & Restore")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(model.history.count)-\(model.favs.count)-\(withAccount)") { makeFile() }
        .alert("Restore Backup", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { b in
            Button("Restore") {
                let n = model.applyBackup(b)
                message = n > 0 ? String(localized: "Added \(n) items to your history.") : String(localized: "Your history already has everything in this backup.")
                pending = nil
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: { b in
            Text("\(b.history.count) in history · \(b.favs?.count ?? 0) favorites\nCreated \(b.created.formatted(date: .abbreviated, time: .shortened))")
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) { message = nil }
        }
    }

    private func importFile(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        guard let d = AppModel.readPicked(url), let b = AppModel.readHistoryBackup(d) else {
            message = String(localized: "This file isn't a URROX backup."); return
        }
        pending = b
    }

    private func makeFile() {
        guard let d = model.historyBackupData(withAccount: withAccount) else { exportURL = nil; return }
        let day = Date().formatted(.iso8601.year().month().day())
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("URROX-backup-\(day).json")
        do { try d.write(to: u, options: .atomic); exportURL = u } catch { exportURL = nil }
    }
}

/// XMLTV guide sources: add, remove, refresh; how many channels were matched.
struct EPGSourcesScreen: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    private let guide = Guide.shared

    var body: some View {
        List {
            Section {
                let (matched, total) = guide.stats(model.channels)
                LabeledContent("Channels with a guide") { Text("\(matched) / \(total)").monospacedDigit() }
                if !guide.status.isEmpty { Text(guide.status).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                ForEach(guide.urls, id: \.self) { u in
                    Text(verbatim: u).font(.footnote).lineLimit(2).textSelection(.enabled)
                        .environment(\.layoutDirection, .leftToRight)
                        .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { guide.remove(u) } }
                }
                HStack {
                    TextField("https://…/epg.xml", text: $text)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .environment(\.layoutDirection, .leftToRight)
                        .onSubmit(add)
                    Button("Add", action: add).disabled(text.trimmed.isEmpty)
                }
            } header: {
                Text("Guide Links (XMLTV)")
            }
            Section {
                Button { Task { await guide.load(force: true) } } label: {
                    HStack { Label("Refresh Guide Now", systemImage: "arrow.clockwise"); Spacer(); if guide.busy { ProgressView() } }
                }
                .disabled(guide.busy || guide.urls.isEmpty)
            }
        }
        .navigationTitle("Program Guide")
    }

    private func add() { guide.add(text); text = "" }
}
