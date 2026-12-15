import SwiftUI

/// Watch history, newest first, grouped by day. One entry per series (furthest episode). Swipe to remove.
struct HistoryScreen: View {
    @Environment(AppModel.self) private var model
    @State private var confirmClear = false

    var body: some View {
        let items = model.displayHistory
        let groups = Dictionary(grouping: items) { Calendar.current.startOfDay(for: $0.ts) }
        let days = groups.keys.sorted(by: >)
        List {
            ForEach(days, id: \.self) { day in
                Section(header: Text(dayTitle(day))) {
                    ForEach(groups[day] ?? []) { h in
                        Button { open(h) } label: { HistoryRow(item: h) }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("Remove", systemImage: "trash", role: .destructive) { model.removeHistory(h) }
                            }
                            .contextMenu {
                                Button(h.type == "live" ? LocalizedStringKey("Watch") : LocalizedStringKey("Resume"), systemImage: "play.fill") { open(h) }
                                if h.type != "live" {
                                    Button("Go to Details", systemImage: "info.circle") { AppRouter.shared.push(.vod(PlaybackLauncher.vod(for: h))) }
                                }
                                Button("Remove from History", systemImage: "trash", role: .destructive) { model.removeHistory(h) }
                            }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if items.isEmpty {
                ContentUnavailableView("No History", systemImage: "clock.arrow.circlepath",
                                       description: Text("Movies, episodes and channels you watch appear here."))
            }
        }
        .navigationTitle("Watch History")
    }

    private func open(_ h: HistoryItem) {
        if h.type == "live" {
            let id = String(h.key.dropFirst(5))
            if let ch = model.channels.first(where: { $0.id == id }) {
                PlaybackLauncher.playChannel(ch, in: model.channels.filter { $0.categoryId == ch.categoryId })
            }
        } else {
            PlaybackLauncher.resume(h)
        }
    }

    private func dayTitle(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return String(localized: "Today") }
        if Calendar.current.isDateInYesterday(d) { return String(localized: "Yesterday") }
        return d.formatted(date: .complete, time: .omitted)
    }
}

private struct HistoryRow: View {
    let item: HistoryItem
    var body: some View {
        HStack(spacing: 14) {
            Artwork(url: item.image, displayWidth: 110, contentMode: item.type == "live" ? .fit : .fill, fallbackTitle: String(item.title.prefix(2)))
                .frame(width: 104, height: 58)
                .clipShape(.rect(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .bottom) {
                    if item.dur > 0 && item.type != "live" {
                        ProgressCapsule(value: item.finished ? 1 : item.progressFraction, height: 3).padding(6)
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(VodMeta.cleanTitle(item.title)).font(.body.weight(.semibold)).lineLimit(1)
                Text(item.type == "live" ? String(localized: "Live") : item.progressLine)
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                Text(item.ts.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
