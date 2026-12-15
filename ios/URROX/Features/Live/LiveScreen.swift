import SwiftUI

// 0.5s: a column of channel logos, each with what's on right now and a thin red progress line — a TV guide you can read.
// User: wants the match / the news now. Category chips on top, one tap to watch, the full guide one tap away.

struct LiveScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.metrics) private var m
    @State private var category: String = LiveScreen.all
    @State private var query = ""
    @State private var filtered: [Channel] = []
    @State private var linking: Channel?
    private let guide = Guide.shared

    static let all = "__all", favorites = "__fav"

    private var favIds: Set<String> { Set(model.favs.compactMap { $0.hasPrefix("live:") ? String($0.dropFirst(5)) : nil }) }

    private var inCategory: [Channel] {
        switch category {
        case Self.all: return model.channels
        case Self.favorites: let f = favIds; return model.channels.filter { f.contains($0.id) }
        default: return model.channels.filter { $0.categoryId == category }
        }
    }

    var body: some View {
        let list = query.isEmpty ? inCategory : filtered
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                Section {
                    NowWatchingCard()
                    if model.channels.isEmpty && model.loading {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                    } else if list.isEmpty {
                        ContentUnavailableView(query.isEmpty ? LocalizedStringKey("No Channels") : LocalizedStringKey("No Results"),
                                               systemImage: query.isEmpty ? "tv.slash" : "magnifyingglass",
                                               description: Text(query.isEmpty ? LocalizedStringKey("This category is empty.") : LocalizedStringKey("Try a different name or number.")))
                            .padding(.top, 40)
                    } else {
                        ForEach(list) { ch in
                            ChannelRow(channel: ch, isFavorite: favIds.contains(ch.id)) {
                                PlaybackLauncher.playChannel(ch, in: list)
                            }
                            .contextMenu {
                                Button("Watch", systemImage: "play.fill") { PlaybackLauncher.playChannel(ch, in: list) }
                                Button(favIds.contains(ch.id) ? LocalizedStringKey("Remove from Favorites") : LocalizedStringKey("Add to Favorites"),
                                       systemImage: favIds.contains(ch.id) ? "heart.slash" : "heart") { model.toggleFav("live:\(ch.id)") }
                                NavigationLink(value: Route.channel(ch)) { Label("Channel Details", systemImage: "info.circle") }
                                Button("Link Program Guide", systemImage: "list.bullet.rectangle") { linking = ch }
                            }
                            Divider().padding(.leading, m.margin + 92)
                        }
                    }
                } header: {
                    CategoryChips(selection: $category, items: chips)
                        .padding(.vertical, 8)
                        .background(.bar)
                }
            }
            .padding(.bottom, 24)
        }
        .navigationTitle("Live TV")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Channel name or number")
        .task(id: "\(query)|\(category)|\(model.channels.count)") { await search() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.guide(categoryId: category == Self.all || category == Self.favorites ? nil : category)) {
                    Label("Guide", systemImage: "calendar.day.timeline.left")
                }
                .accessibilityIdentifier("live.guide")
            }
        }
        .refreshable { await model.loadAll(force: true); await guide.load(force: true) }
        .sheet(item: $linking) { ch in EPGLinkSheet(channel: ch) }
    }

    private var chips: [CategoryChips.Item] {
        var out = [CategoryChips.Item(id: Self.all, title: String(localized: "All"))]
        if !favIds.isEmpty { out.append(.init(id: Self.favorites, title: String(localized: "Favorites"))) }
        out += model.liveCats.map { .init(id: $0.id, title: $0.name) }
        return out
    }

    private func search() async {
        guard !query.isEmpty else { filtered = []; return }
        try? await Task.sleep(for: .milliseconds(220))
        guard !Task.isCancelled else { return }
        let t = SearchNorm.tokens(query)
        let pool = inCategory
        if let n = Int(query.trimmed) {
            filtered = pool.filter { $0.num == n } + (await SearchNorm.filter(pool, t, limit: 300) { $0.name }).filter { $0.num != n }
        } else {
            filtered = await SearchNorm.filter(pool, t, limit: 300) { $0.name }
        }
    }
}

/// Horizontal chip row (categories). The selected chip is solid; others are glass.
struct CategoryChips: View {
    struct Item: Identifiable, Hashable { let id: String; let title: String }
    @Binding var selection: String
    let items: [Item]
    @Environment(\.metrics) private var m

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(items) { it in
                        let on = it.id == selection
                        Button { withAnimation(Motion.snappy) { selection = it.id } } label: {
                            Text(it.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 14).frame(height: 34)
                                .foregroundStyle(on ? Color(uiColor: .systemBackground) : .primary)
                                .background(on ? Color.primary : Color.primary.opacity(0.08), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .id(it.id)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, m.margin, for: .scrollContent)
            .onChange(of: selection) { _, s in withAnimation { proxy.scrollTo(s, anchor: .center) } }
        }
        .frame(height: 38)
    }
}

/// One channel: logo tile, number + name, current programme with progress, what's next.
struct ChannelRow: View {
    let channel: Channel
    var isFavorite = false
    var action: () -> Void
    @Environment(\.metrics) private var m
    private let guide = Guide.shared

    var body: some View {
        let _ = guide.version
        let nn = LiveNowNext(channel)
        Button(action: action) {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Palette.surface)
                    .frame(width: 78, height: 52)
                    .overlay {
                        Artwork(url: channel.icon, displayWidth: 64, contentMode: .fit, fallbackTitle: String(channel.name.prefix(3)), showsPlaceholder: false)
                            .padding(8)
                    }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if channel.num > 0 { Text("\(channel.num)").font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(.secondary) }
                        Text(channel.displayName).font(.body.weight(.semibold)).lineLimit(1)
                        if isFavorite { Image(systemName: "heart.fill").font(.caption2).foregroundStyle(Palette.brand) }
                    }
                    if let now = nn.now {
                        Text(now.title).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        HStack(spacing: 8) {
                            ProgressCapsule(value: now.progress, height: 3, track: .primary.opacity(0.12), fill: Palette.live).frame(maxWidth: 120)
                            if let next = nn.next {
                                Text("Next \(LiveNowNext.time(next.start)) · \(next.title)").font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .padding(.horizontal, m.margin)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityIdentifier("channel.row")
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Plays the channel"))
    }
}

/// While a live channel keeps playing in Picture in Picture, a card on top of Live TV brings it back full screen.
private struct NowWatchingCard: View {
    @Environment(PlayerController.self) private var pc
    @Environment(\.metrics) private var m
    var body: some View {
        if let r = pc.req, r.type == "live", !pc.fullscreen {
            Button { pc.fullscreen = true } label: {
                HStack(spacing: 14) {
                    Artwork(url: r.image, displayWidth: 64, contentMode: .fit, fallbackTitle: String(r.title.prefix(3)), showsPlaceholder: false)
                        .frame(width: 64, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Now Watching").font(.caption.weight(.semibold)).foregroundStyle(Palette.live)
                        Text(r.title).font(.body.weight(.semibold)).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.body.weight(.semibold))
                }
                .padding(14)
                .background(Palette.surface, in: .rect(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.lift)
            .padding(.horizontal, m.margin)
            .padding(.vertical, 8)
            .accessibilityHint(Text("Return to Player"))
        }
    }
}
