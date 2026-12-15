import SwiftUI

/// One channel: what's on now, today's schedule, watch / favorite / link the program guide.
struct ChannelDetailScreen: View {
    let channel: Channel
    @Environment(AppModel.self) private var model
    @Environment(\.metrics) private var m
    @State private var linking = false
    private let guide = Guide.shared

    var body: some View {
        let _ = guide.version
        let nn = LiveNowNext(channel)
        let fav = model.isFav("live:\(channel.id)")
        let today = nn.all.filter { $0.end > Date() && Calendar.current.isDateInToday($0.start) || $0.isNow }
        List {
            Section {
                VStack(spacing: 16) {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(Palette.surface)
                        .frame(width: 180, height: 120)
                        .overlay {
                            Artwork(url: channel.icon, displayWidth: 150, contentMode: .fit, fallbackTitle: channel.name, showsPlaceholder: false)
                                .padding(18)
                        }
                    VStack(spacing: 4) {
                        Text(channel.displayName).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                        if let now = nn.now {
                            Text(now.title).font(.subheadline).foregroundStyle(.secondary)
                            ProgressCapsule(value: now.progress, height: 4, track: .primary.opacity(0.12), fill: Palette.live)
                                .frame(width: 200).padding(.top, 4)
                        }
                    }
                    HStack(spacing: 12) {
                        PrimaryPlayButton(title: String(localized: "Watch Live")) {
                            let list = model.channels.filter { $0.categoryId == channel.categoryId }
                            PlaybackLauncher.playChannel(channel, in: list.isEmpty ? [channel] : list)
                        }
                        .frame(maxWidth: 240)
                        GlassIconButton(systemImage: fav ? "heart.fill" : "heart", label: fav ? "Remove from Favorites" : "Add to Favorites", size: 50) {
                            model.toggleFav("live:\(channel.id)")
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .listRowBackground(Color.clear)
            }
            Section("Schedule") {
                if today.isEmpty {
                    Text(nn.all.isEmpty ? LocalizedStringKey("No program guide for this channel.") : LocalizedStringKey("Nothing else scheduled today."))
                        .foregroundStyle(.secondary)
                    Button("Link Program Guide", systemImage: "list.bullet.rectangle") { linking = true }
                } else {
                    ForEach(today) { p in
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Text(LiveNowNext.time(p.start)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(p.title).font(.body.weight(p.isNow ? .semibold : .regular))
                                if p.isNow { LiveBadgeView() }
                            }
                            Spacer(minLength: 0)
                            if p.start > Date() { ReminderButton(channel: channel, program: p) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            Section {
                Button("Link Program Guide", systemImage: "list.bullet.rectangle") { linking = true }
            } footer: {
                Text("If the guide shows the wrong programs, link this channel to the right guide entry.")
            }
        }
        .navigationTitle(channel.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $linking) { EPGLinkSheet(channel: channel) }
    }
}

/// Manually link a channel to a program-guide channel (or none).
struct EPGLinkSheet: View {
    let channel: Channel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [GuideEntry] = []
    private let guide = Guide.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("No Guide for This Channel", systemImage: "nosign") { guide.link(channel, to: ""); dismiss() }
                    if guide.manual[channel.id] != nil {
                        Button("Automatic Matching", systemImage: "wand.and.stars") { guide.link(channel, to: nil); dismiss() }
                    }
                }
                Section {
                    ForEach(results) { r in
                        Button {
                            guide.link(channel, to: r.id); dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(r.name)
                                    if let now = guide.programsOf(r.id).first(where: { $0.isNow }) {
                                        Text(now.title).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if guide.manual[channel.id] == r.id { Image(systemName: "checkmark").foregroundStyle(Palette.brand) }
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                }
            }
            .overlay {
                if guide.guideChannels.isEmpty {
                    ContentUnavailableView("No Program Guide", systemImage: "list.bullet.rectangle",
                                           description: Text("Add a guide source (XMLTV) in Settings › Lists."))
                }
            }
            .searchable(text: $query, prompt: "Guide channel name")
            .task(id: query) {
                try? await Task.sleep(for: .milliseconds(200))
                let all = guide.guideChannels
                let t = SearchNorm.tokens(query.isEmpty ? channel.name : query)
                let found = await SearchNorm.filter(all.map { GuideEntry(id: $0.id, name: $0.name) }, t, limit: 200) { $0.name }
                results = (found.isEmpty && query.isEmpty ? Array(all.prefix(200).map { GuideEntry(id: $0.id, name: $0.name) }) : found)
            }
            .navigationTitle(channel.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

private struct GuideEntry: Identifiable, Sendable { let id: String; let name: String }
