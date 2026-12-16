import SwiftUI

struct GuideSettingsScreen: View {
    @State private var guide = Guide.shared
    @State private var url = ""
    var body: some View {
        Form {
            Section("XMLTV Sources") {
                ForEach(guide.urls, id: \.self) { source in
                    HStack {
                        // Host only: URLs may contain account credentials.
                        Text(URL(string: source)?.host ?? "XMLTV")
                        Spacer()
                        Button(role: .destructive) { guide.remove(source) } label: { Image(systemName: "trash") }
                            .disabled(guide.busy)
                    }
                }
                TextField("XMLTV URL", text: $url)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Add Guide") {
                    guide.add(url); url = ""
                }.disabled(url.isEmpty || guide.busy)
            }
            Section {
                Button("Refresh Guide") { Task { await guide.load(force: true) } }.disabled(guide.busy)
                if guide.busy { ProgressView() }
                if !guide.status.isEmpty { Text(guide.status).foregroundStyle(.secondary) }
            }
        }.navigationTitle("Program Guide")
    }
}

struct ChannelGuideScreen: View {
    let channel: Channel
    @Environment(\.dismiss) private var dismiss
    @State private var guide = Guide.shared
    @State private var linking = false
    var body: some View {
        List {
            if let programs = guide.programs(for: channel), !programs.isEmpty {
                ForEach(programs.filter { $0.end > Date() }, id: \.self) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.title).font(.headline)
                        HStack {
                            Text(item.start, style: .time); Text("–"); Text(item.end, style: .time)
                            if item.isNow { Text("Now").foregroundStyle(.red) }
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else { ContentUnavailableView("No Program Data", systemImage: "calendar") }
        }
        .navigationTitle(channel.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItem(placement: .primaryAction) { Button("Link Channel") { linking = true } }
        }
        .sheet(isPresented: $linking) { NavigationStack { GuideLinkScreen(channel: channel) } }
    }
}

private struct GuideLinkScreen: View {
    let channel: Channel
    @Environment(\.dismiss) private var dismiss
    @State private var guide = Guide.shared
    @State private var query = ""
    var body: some View {
        List {
            Button("Automatic Mapping") { guide.link(channel, to: nil); dismiss() }
            Button("No Guide") { guide.link(channel, to: ""); dismiss() }
            ForEach(guide.guideChannels.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }, id: \.id) { item in
                Button { guide.link(channel, to: item.id); dismiss() } label: {
                    VStack(alignment: .leading) {
                        Text(item.name)
                        Text(item.id).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }.searchable(text: $query).navigationTitle("Link Channel")
    }
}
