import SwiftUI

// 0.5s: a timeline grid — channel logos pinned on the left, programmes as rounded blocks, a red "now" line.

/// Electronic program guide: horizontal time, vertical channels (lazy), pinned channel column and time header,
/// current-time indicator, tap to watch or read programme details.
struct GuideScreen: View {
    let categoryId: String?
    @Environment(AppModel.self) private var model
    @Environment(\.metrics) private var m
    @State private var category: String?
    @State private var position = ScrollPosition()
    @State private var selected: Program?
    @State private var windowStart = GuideScreen.startOfWindow()
    private let guide = Guide.shared

    private var ptsPerMinute: CGFloat { m.isWide ? 6 : 4 }
    private var channelWidth: CGFloat { m.isWide ? 170 : 96 }
    private let rowHeight: CGFloat = 66
    private let hours = 10

    private var channels: [Channel] {
        guard let c = category else { return model.channels }
        return model.channels.filter { $0.categoryId == c }
    }

    var body: some View {
        let _ = guide.version
        let list = channels
        let width = CGFloat(hours * 60) * ptsPerMinute
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                Section {
                    ForEach(list) { ch in
                        GuideRow(channel: ch, list: list, windowStart: windowStart, hours: hours, ptsPerMinute: ptsPerMinute,
                                 channelWidth: channelWidth, height: rowHeight, select: { selected = $0 })
                    }
                } header: {
                    TimeHeader(windowStart: windowStart, hours: hours, ptsPerMinute: ptsPerMinute, channelWidth: channelWidth)
                }
            }
            .frame(width: channelWidth + width, alignment: .leading)
            .overlay(alignment: .topLeading) { NowLine(windowStart: windowStart, ptsPerMinute: ptsPerMinute, channelWidth: channelWidth) }
        }
        .scrollPosition($position)
        .environment(\.layoutDirection, .leftToRight)
        .overlay {
            if list.isEmpty {
                ContentUnavailableView("No Channels", systemImage: "tv.slash")
            } else if guide.guideChannels.isEmpty {
                ContentUnavailableView("No Program Guide", systemImage: "list.bullet.rectangle",
                                       description: Text("Add a guide source (XMLTV) in Settings › Lists."))
                    .background(.background)
            }
        }
        .navigationTitle("Guide")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Now") { scrollToNow(animated: true) }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Category", selection: $category) {
                        Text("All Channels").tag(String?.none)
                        ForEach(model.liveCats) { Text($0.name).tag(Optional($0.id)) }
                    }
                } label: { Label("Category", systemImage: "line.3.horizontal.decrease.circle") }
            }
        }
        .onAppear {
            if category == nil { category = categoryId }
            scrollToNow(animated: false)
        }
        .sheet(item: $selected) { p in ProgramSheet(program: p) .presentationDetents([.medium]) }
        .task {
            // Keep the window and the "now" line current.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                let s = Self.startOfWindow()
                if s != windowStart { windowStart = s }
            }
        }
    }

    private func scrollToNow(animated: Bool) {
        let x = max(0, CGFloat(Date().timeIntervalSince(windowStart) / 60) * ptsPerMinute - 40)
        if animated { withAnimation(Motion.standard) { position.scrollTo(x: x) } } else { position.scrollTo(x: x) }
    }

    /// Half an hour before now, on a half-hour boundary.
    static func startOfWindow() -> Date {
        let now = Date().addingTimeInterval(-30 * 60)
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        var c = comps; c.minute = (comps.minute ?? 0) < 30 ? 0 : 30
        return Calendar.current.date(from: c) ?? now
    }
}

struct Program: Identifiable, Hashable {
    let channel: Channel
    let item: EpgItem
    var id: String { channel.id + item.id }
}

private struct GuideRow: View {
    let channel: Channel
    let list: [Channel]
    let windowStart: Date
    let hours: Int
    let ptsPerMinute: CGFloat
    let channelWidth: CGFloat
    let height: CGFloat
    var select: (Program) -> Void
    private let guide = Guide.shared

    var body: some View {
        let end = windowStart.addingTimeInterval(TimeInterval(hours * 3600))
        let progs = (guide.programs(for: channel) ?? []).filter { $0.end > windowStart && $0.start < end }
        HStack(spacing: 0) {
            Color.clear.frame(width: channelWidth, height: height)
            ZStack(alignment: .leading) {
                if progs.isEmpty {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface.opacity(0.6))
                        .overlay(alignment: .leading) { Text("No guide information").font(.caption).foregroundStyle(.tertiary).padding(.leading, 12) }
                        .padding(3)
                }
                ForEach(progs) { p in
                    let s = max(p.start, windowStart), e = min(p.end, end)
                    let x = CGFloat(s.timeIntervalSince(windowStart) / 60) * ptsPerMinute
                    let w = max(CGFloat(e.timeIntervalSince(s) / 60) * ptsPerMinute, 2)
                    Button {
                        if p.isNow { PlaybackLauncher.playChannel(channel, in: list) } else { select(Program(channel: channel, item: p)) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.title).font(.footnote.weight(p.isNow ? .semibold : .regular)).lineLimit(1)
                            Text(LiveNowNext.time(p.start)).font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .frame(width: max(w - 4, 0), height: height - 6, alignment: .leading)
                        .background(p.isNow ? Palette.brand.opacity(0.22) : Palette.surface, in: .rect(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .offset(x: x + 2)
                    .accessibilityLabel(Text("\(p.title), \(LiveNowNext.time(p.start))"))
                }
            }
            .frame(width: CGFloat(hours * 60) * ptsPerMinute, height: height, alignment: .leading)
        }
        .overlay(alignment: .leading) {
            Button { PlaybackLauncher.playChannel(channel, in: list) } label: {
                HStack(spacing: 8) {
                    Artwork(url: channel.icon, displayWidth: 48, contentMode: .fit, fallbackTitle: String(channel.name.prefix(3)), showsPlaceholder: false)
                        .frame(width: 44, height: 32)
                    if channelWidth > 120 { Text(channel.displayName).font(.caption.weight(.semibold)).lineLimit(2) }
                }
                .padding(.horizontal, 8)
                .frame(width: channelWidth, height: height, alignment: .leading)
                .background(.background)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Watch \(channel.name)"))
            .visualEffect { content, proxy in
                content.offset(x: max(0, -proxy.frame(in: .scrollView).minX))
            }
        }
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct TimeHeader: View {
    let windowStart: Date
    let hours: Int
    let ptsPerMinute: CGFloat
    let channelWidth: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: channelWidth)
            ForEach(0..<(hours * 2), id: \.self) { i in
                let t = windowStart.addingTimeInterval(TimeInterval(i * 1800))
                Text(t.formatted(date: .omitted, time: .shortened))
                    .font(.caption.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 30 * ptsPerMinute, alignment: .leading)
                    .padding(.leading, 4)
            }
        }
        .frame(height: 34)
        .background(.bar)
        .overlay(alignment: .leading) {
            Color.clear.frame(width: channelWidth, height: 34).background(.bar)
                .visualEffect { content, proxy in content.offset(x: max(0, -proxy.frame(in: .scrollView).minX)) }
        }
    }
}

private struct NowLine: View {
    let windowStart: Date
    let ptsPerMinute: CGFloat
    let channelWidth: CGFloat
    var body: some View {
        TimelineView(.everyMinute) { ctx in
            let x = channelWidth + CGFloat(ctx.date.timeIntervalSince(windowStart) / 60) * ptsPerMinute
            Rectangle().fill(Palette.live).frame(width: 2).frame(maxHeight: .infinity)
                .offset(x: x)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct ProgramSheet: View {
    let program: Program
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(program.item.title).font(.title2.weight(.bold))
            Text("\(program.channel.name) · \(LiveNowNext.time(program.item.start))–\(LiveNowNext.time(program.item.end))")
                .font(.subheadline).foregroundStyle(.secondary)
            Text(program.item.start.formatted(date: .complete, time: .omitted)).font(.footnote).foregroundStyle(.secondary)
            Spacer()
            if program.item.start > Date() {
                ReminderButton(channel: program.channel, program: program.item, compact: false)
                    .buttonStyle(.glass).controlSize(.large)
            }
            Button {
                dismiss()
                PlaybackLauncher.playChannel(program.channel, in: [program.channel])
            } label: { Label("Watch Channel", systemImage: "play.fill").frame(maxWidth: .infinity) }
                .buttonStyle(.glassProminent).tint(Palette.brand).controlSize(.large)
        }
        .padding(24)
    }
}
