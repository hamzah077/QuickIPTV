import SwiftUI

/// Season selector + horizontally scrolling episode cards (still, number, title, description, duration,
/// progress, download state). Tapping plays; the queue enables Next Episode in the player.
struct EpisodesSection: View {
    let detail: DetailModel
    @Environment(\.metrics) private var m
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if detail.seasonNumbers.count > 1 {
                    Menu {
                        Picker("Season", selection: Binding(get: { detail.season }, set: { detail.season = $0 })) {
                            ForEach(detail.seasonNumbers, id: \.self) { n in Text("Season \(n)").tag(n) }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("Season \(detail.season)").font(TypeScale.shelfTitle)
                            Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                        }
                        .foregroundStyle(.primary)
                    }
                    .accessibilityLabel(Text("Season \(detail.season)"))
                    .accessibilityHint(Text("Choose a season"))
                } else {
                    Text("Episodes").font(TypeScale.shelfTitle).accessibilityAddTraits(.isHeader)
                }
                Spacer()
                Text("\(detail.episodesInSeason.count) episodes").font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.horizontal, m.margin)

            if detail.loading {
                SkeletonShelf(wide: true)
            } else if detail.episodesInSeason.isEmpty {
                Text("No episodes available.").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, m.margin)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: m.shelfSpacing) {
                            ForEach(detail.episodesInSeason) { e in EpisodeCard(detail: detail, episode: e).id(e.id) }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollIndicators(.hidden)
                    .contentMargins(.horizontal, m.margin, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned)
                    .scrollClipDisabled()
                    .onAppear { scrollToCurrent(proxy) }
                    .onChange(of: detail.season) { _, _ in scrollToCurrent(proxy) }
                }
            }
        }
    }

    private func scrollToCurrent(_ proxy: ScrollViewProxy) {
        guard let e = PlaybackLauncher.resumeEpisode(series: detail.vod, all: detail.allEpisodes)?.episode,
              e.season == detail.season else { return }
        proxy.scrollTo(e.id, anchor: .leading)
    }
}

private struct EpisodeCard: View {
    let detail: DetailModel
    let episode: Episode
    @Environment(\.metrics) private var m
    @Environment(AppModel.self) private var model

    private var key: String { "ep:\(episode.id)" }
    private var tmdb: TMDBEpisode? { detail.episodeArt[episode.num] }

    var body: some View {
        let w = m.wideWidth
        let h = model.history.first { $0.key == key }
        let overview = !(tmdb?.overview ?? "").isEmpty ? tmdb!.overview : episode.plot
        let name = !episode.title.isEmpty && !episode.title.contains(detail.vod.name) ? episode.title : (tmdb?.name ?? "")
        VStack(alignment: .leading, spacing: 8) {
            Button { PlaybackLauncher.playEpisode(episode, series: detail.vod, all: detail.allEpisodes) } label: {
                Artwork(url: tmdb?.still.isEmpty == false ? tmdb!.still : (episode.image.isEmpty ? (detail.art.backdrop ?? detail.vod.icon) : episode.image),
                        displayWidth: w)
                    .frame(width: w, height: w * 9 / 16)
                    .overlay(alignment: .bottomLeading) {
                        if let h, h.dur > 0, h.pos > 30 {
                            ProgressCapsule(value: h.finished ? 1 : h.progressFraction, height: 4).padding(10)
                        }
                    }
                    .overlay {
                        Image(systemName: "play.fill").font(.title2).foregroundStyle(.white)
                            .padding(14).background(.black.opacity(0.35), in: .circle)
                            .opacity(0.9)
                    }
                    .clipShape(.rect(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.lift)
            .accessibilityLabel(Text("Play episode \(episode.num)"))
            .accessibilityIdentifier("episode.play")

            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Episode \(episode.num)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    if !name.isEmpty { Text(name).font(.subheadline.weight(.semibold)).lineLimit(1) }
                }
                Spacer(minLength: 6)
                DownloadControl(key: key, request: {
                    let q = SeriesQueue(seriesId: detail.vod.id, name: detail.vod.name, image: detail.vod.icon, list: detail.allEpisodes)
                    return q.index(of: key).flatMap { q.request($0) }
                }, size: 36)
            }
            if !overview.isEmpty {
                Text(overview).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
            }
            if let d = duration {
                Text(d).font(.caption).foregroundStyle(.tertiary)
            }
        }
        .frame(width: w, alignment: .leading)
    }

    private var duration: String? {
        let r = DetailModel.runtime(episode.duration)
        if !r.isEmpty { return r }
        if let t = tmdb?.runtime, t > 0 { return Duration.seconds(t * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)) }
        return nil
    }
}
