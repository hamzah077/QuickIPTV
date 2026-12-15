import SwiftUI

/// A horizontally scrolling content row with a title and an optional "See All" action.
/// Lazy, view-aligned paging, consistent margins from LayoutMetrics.
struct Shelf<Item: Identifiable, Cell: View>: View {
    let title: LocalizedStringKey
    var subtitle: String? = nil
    let items: [Item]
    var seeAll: (() -> Void)? = nil
    @ViewBuilder let cell: (Item) -> Cell
    @Environment(\.metrics) private var m

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ShelfHeader(title: title, subtitle: subtitle, action: seeAll)
                .padding(.horizontal, m.margin)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: m.shelfSpacing) {
                    ForEach(items) { cell($0) }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, m.margin, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }
    }
}

struct ShelfHeader: View {
    let title: LocalizedStringKey
    var subtitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            if let action {
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(title).font(TypeScale.shelfTitle)
                        Image(systemName: "chevron.forward").font(.subheadline.weight(.bold)).foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("See All"))
            } else {
                Text(title).font(TypeScale.shelfTitle)
            }
            if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
        }
        .accessibilityAddTraits(.isHeader)
    }
}
