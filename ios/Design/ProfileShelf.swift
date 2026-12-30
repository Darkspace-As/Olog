import SwiftUI

// Retain transient state across source switches, not across archive changes.
// Only layout preferences belong in defaults. Queries and account names stay in memory.
@Observable final class ShelfWorkspace {
    var selected: ShelfSelection?
    var orders = ShelfPositionMemory()
    var search = ""
    var order = "总时长"
    var segment = "拥有游戏"
    var progress = ""
    var ownership = ShelfOwnership.all
    var wishSearch = ""
    var wishOrder = "添加时间"
    var wishFilter = "全部"
    var device = ""
    var computer = ComputerFilter()
    var facet = DesktopFacet.all
    var combined = WorkFilter()
    @ObservationIgnored let pcScroll = ShelfAnchor()
    @ObservationIgnored let allScroll = ShelfAnchor()
}

struct ShelfWorkspaceHost<Content: View>: View {
    let space: ProfileSpace
    @ViewBuilder let content: (ShelfWorkspace) -> Content
    @State private var model = ShelfWorkspace()
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        ZStack {
            content(model).id(space)
                .transition(reduce ? .identity : .opacity)
        }.gameSelection(space)
    }
}

final class ShelfAnchor {
    var offset: CGFloat = 0
}

/// Wait for the filtered rows to exist before restoring. Loading placeholders
/// and navigation transitions must never replace a user's last resting offset.
struct ShelfScroll: ViewModifier {
    let anchor: ShelfAnchor
    let ready: Bool
    let reset: [String]
    @State private var position = ScrollPosition(edge: .top)
    @State private var pending = true
    func body(content: Content) -> some View {
        content.scrollPosition($position)
            .onScrollPhaseChange { _,phase,context in
                if ready && phase == .idle && position.isPositionedByUser {
                    let geometry = context.geometry
                    anchor.offset = max(0, geometry.contentOffset.y + geometry.contentInsets.top)
                }
            }
            .onChange(of: reset) { _,_ in anchor.offset = 0; pending = false }
            .task(id: ready) {
                guard ready, pending else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                if anchor.offset > 0 { position.scrollTo(y: anchor.offset) }
                pending = false
            }
    }
}

struct ShelfLayoutMenu: View {
    @Binding var selection: String
    let prefix: String
    var platform = false
    private var entries: [(String,String,String)] {
        var items = [("list","标准","list.bullet"), ("compact","紧凑","list.bullet.below.rectangle"),
                     ("grid","收藏视图","rectangle.grid.2x2")]
        if platform { items += [("tree","平台树","list.bullet.indent"), ("automatic","自动","wand.and.stars")] }
        return items
    }
    var body: some View {
        let selected = entries.first { $0.0 == selection }
        Menu {
            ForEach(entries.indices, id: \.self) { index in
                let entry = entries[index]
                Button {
                    selection = entry.0
                } label: {
                    Label(entry.1, systemImage: selection == entry.0 ? "checkmark" : entry.2)
                }.accessibilityIdentifier(prefix + ".presentation." + entry.0)
            }
        } label: {
            Label("游戏库布局", systemImage: selected?.2 ?? "list.bullet")
        }.accessibilityLabel("游戏库布局").accessibilityValue(selected?.1 ?? "标准")
            .accessibilityIdentifier(prefix + ".presentation")
    }
}

struct ShelfTabs: View {
    let title: String
    let labels: [String]
    @Binding var selection: String
    @Environment(\.dynamicTypeSize) private var size

    private var choices: some View {
        ForEach(labels, id: \.self) { label in
            Text(label).tag(label).accessibilityIdentifier(label)
        }
    }
    var body: some View {
        Group {
            if size >= .xxLarge {
                Menu {
                    Picker(title, selection: $selection) { choices }.pickerStyle(.inline)
                } label: {
                    HStack {
                        Text(selection).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Image(systemName: "arrow.left.arrow.right").imageScale(.small)
                    }.font(PlayLogUI.itemTitle).frame(minHeight: 44).padding(.horizontal, 12)
                        .contentShape(Rectangle())
                }.buttonStyle(.glass).accessibilityLabel(title).accessibilityValue(selection)
            } else {
                Picker(title, selection: $selection) { choices }
                    .pickerStyle(.segmented).frame(minHeight: PlayLogUI.touchTarget)
            }
        }.gameSelection(selection)
    }
}

/// One search field and one sort gesture for every profile space. Filtering
/// remains source specific, e.g. local media, platform purchases, or editions.
struct ShelfControls<Filters: View>: View {
    @Binding var query: String
    @Binding var order: String
    let prefix: String
    var ratings = false
    var wishes = false
    var filtered = false
    var filterValue = ""
    @ViewBuilder var filters: () -> Filters
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.playlogAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var search: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("搜索", text: $query).focused($focused).frame(minHeight: 44)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityLabel("搜索游戏名称")
                .accessibilityIdentifier(prefix + (wishes ? ".wishSearch" : ".search"))
                .submitLabel(.search).onSubmit { focused = false }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }.accessibilityLabel("清空搜索").foregroundStyle(.secondary)
            }
        }.font(focused || size >= .xxLarge ? PlayLogUI.bodyFont : PlayLogUI.secondaryFont)
            .padding(.horizontal, 8).frame(minHeight: 44)
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: PlayLogUI.controlRadius)
                    .fill(Color.secondary.opacity(0.10)).padding(.vertical, focused || !query.isEmpty ? 0 : 5)
            }
    }

    private var keys: [String] {
        wishes ? ["名称","价格","添加时间"] : ["名称","总时长","两周时长",ratings ? "评分" : "成就"]
    }
    private var active: String {
        let key = ProfileMetric.key(order)
        switch key {
        case "记录时长", "平台时长": return "总时长"
        case "记录近两周", "平台近两周": return "两周时长"
        case "最低价": return "价格"
        case "成就经验", "成就点数", "奖杯数", "奖杯进度", "成就数": return "成就"
        default: return key
        }
    }
    private func heading(_ key: String) -> some View {
        let selected = active == key
        let up = ProfileMetric.ascending(order)
        return Button {
            order = ProfileMetric.nextOrder(key, current: order)
        } label: {
            HStack(spacing: 2) {
                Text(key).lineLimit(size.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.8)
                if selected {
                    Image(systemName: up ? "arrow.up" : "arrow.down")
                        .font(.caption2.bold()).accessibilityHidden(true)
                }
            }.font(.caption.weight(selected ? .bold : .medium))
                .foregroundStyle(selected ? accent : Color.secondary)
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }.accessibilityLabel(selected ? ProfileMetric.key(order) : key)
            .accessibilityIdentifier(prefix + ".sort." + key)
            .accessibilityValue(selected ? (up ? "升序" : "降序") : "")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var filter: some View {
        Menu { filters() } label: {
            Image(systemName: filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                .font(.body.weight(.medium)).foregroundStyle(filtered ? accent : Color.primary)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel("筛选").accessibilityValue(filterValue)
            .accessibilityIdentifier(prefix + ".filters")
    }
    private var headings: some View {
        let count = size.isAccessibilitySize ? (size >= .accessibility3 ? 1 : 2) : keys.count
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 44), spacing: 0), count: count), spacing: 0) {
            ForEach(keys, id: \.self) { heading($0) }
        }
    }
    var body: some View {
        let wide = size >= .xLarge || !query.isEmpty
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                search.frame(width: focused || wide ? nil : 66)
                if focused {
                    Button("完成") { focused = false }.font(PlayLogUI.bodyFont).foregroundStyle(accent)
                        .fixedSize().frame(minWidth: 44, minHeight: 44)
                } else {
                    if !wide { headings }
                    filter
                }
            }
            if wide && !focused { headings }
            if !focused && !keys.contains(ProfileMetric.key(order)) {
                let raw = ProfileMetric.key(order)
                Button {
                    order = ProfileMetric.nextOrder(raw, current: order)
                } label: {
                    Label(raw, systemImage: ProfileMetric.ascending(order) ? "arrow.up" : "arrow.down")
                        .font(PlayLogUI.secondaryFont.bold()).foregroundStyle(accent)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }.accessibilityValue(ProfileMetric.ascending(order) ? "升序" : "降序")
            }
        }.buttonStyle(.plain).gameSelection(order)
            .animation(reduced ? nil : GameMotion.selection, value: focused)
    }
}

struct ShelfMetricStrip: View {
    let values: [(String,String)]
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let arrangement = size >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        arrangement {
            ForEach(values.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 3) {
                    Text(values[i].1).font(PlayLogUI.largeValue).gameNumber(values[i].1)
                        .lineLimit(size >= .xxLarge ? nil : 1).minimumScaleFactor(0.60)
                    Text(values[i].0).font(.caption).opacity(0.84)
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(values[i].0 + " " + values[i].1)
            }
        }
    }
}

struct ShelfHighlight<Art: View>: View {
    let title: String
    let symbol: String
    let value: String
    @ViewBuilder let art: () -> Art
    @AppStorage("playlog.cards.large") private var large = false
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.bold()).lineLimit(size.isAccessibilitySize ? nil : 2)
            Label(value, systemImage: symbol).font(.caption2.weight(.medium).monospacedDigit())
                .lineLimit(size.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.8)
        }.foregroundStyle(.white).padding(9)
            .frame(maxWidth: .infinity, minHeight: large ? 132 : 66, alignment: .bottomLeading)
            .background {
                Rectangle().fill(.black).overlay { art() }.clipped()
                LinearGradient(colors: [.black.opacity(0.12), .black.opacity(0.83)], startPoint: .top, endPoint: .bottom)
            }.clipShape(.rect(cornerRadius: PlayLogUI.compactRadius))
            .accessibilityElement(children: .combine)
    }
}

struct ShelfHighlights<Content: View>: View {
    let count: Int
    @ViewBuilder let content: () -> Content
    @AppStorage("playlog.cards.large") private var large = false
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        if count > 1 && (size >= .xxLarge || large) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Group { content() }.containerRelativeFrame(.horizontal) { width, _ in width * 0.88 }
                }.scrollTargetLayout()
            }.scrollTargetBehavior(.viewAligned)
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: max(1, min(count, 3))), spacing: 6) {
                content()
            }
        }
    }
}

struct ShelfGrid<Content: View>: View {
    let mode: String
    @ViewBuilder let content: () -> Content
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let count = mode == "grid" && !size.isAccessibilitySize ? (width == .regular ? 3 : 2) : 1
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: count),
                  spacing: mode == "grid" ? 14 : (mode == "compact" ? 2 : 8)) { content() }
    }
}

struct ShelfReadingRow<Art: View>: View {
    let mode, title, order: String
    let total, recent: Int64?
    let awards: ShelfAwards
    var source = ""
    var rating: Int?
    var rated = false
    var status = ""
    var extra = ""
    @ViewBuilder let art: () -> Art
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.playlogAccent) private var accent
    private var compact: Bool { mode == "compact" }
    private var stacked: Bool { size >= .xxLarge }
    private var key: String { ProfileMetric.key(order) }
    private var focus: String {
        if key.contains("两周") { return "两周时长" }
        if key.contains("时长") { return "总时长" }
        if key.contains("成就") || key.contains("奖杯") { return "成就" }
        return key
    }
    private var score: String { rating.map { "\($0)/10" } ?? "—" }
    private func metric(_ title: String, _ value: String, _ alignment: Alignment) -> some View {
        let selected = focus == title
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) {
                if stacked { Text(title).foregroundStyle(.secondary) }
                if title == "评分" { Image(systemName: "star.fill").foregroundStyle(.orange) }
                if title == "成就", awards.ratio == 1 {
                    Image(systemName: "trophy.fill").foregroundStyle(.orange)
                }
                Text(value).monospacedDigit().fontWeight(selected ? .bold : .regular)
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
            }.lineLimit(stacked ? nil : 1).minimumScaleFactor(0.73)
             .frame(maxWidth: .infinity, alignment: stacked ? .leading : alignment)
            if title == "成就", let ratio = awards.ratio {
                ProgressView(value: ratio).progressViewStyle(.linear)
                    .tint(ratio == 1 ? .orange : accent).accessibilityHidden(true)
            }
        }.font(PlayLogUI.columnFont).accessibilityElement(children: .ignore)
            .accessibilityLabel(title + " " + value)
    }
    private var numbers: some View {
        let axis = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 4))
        return axis {
            metric("总时长", ProfileMetric.time(total), .leading)
            metric("两周时长", ProfileMetric.time(recent), .center)
            if rated { metric("评分", score, .trailing) }
            else { metric("成就", awards.label, .trailing) }
        }
    }
    private var descriptionLine: String {
        [source, status].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    private var summary: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 5) {
            Text(title).font(PlayLogUI.itemTitle).foregroundStyle(.primary)
                .lineLimit(stacked ? nil : (compact ? 1 : 2))
            if !descriptionLine.isEmpty {
                Text(descriptionLine).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                    .lineLimit(stacked ? nil : (compact ? 1 : 2))
            }
            numbers
            if !extra.isEmpty {
                Text(extra).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var tileValue: String {
        if rated { return "★ " + score }
        if focus == "成就" { return "成就 " + awards.label }
        if focus == "两周时长" { return "两周 " + ProfileMetric.time(recent) }
        return ProfileMetric.time(total)
    }
    private var tile: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear.aspectRatio(1.60, contentMode: .fit).overlay { art() }
                .overlay(alignment: .bottomLeading) {
                    Text(tileValue).font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(.black.opacity(0.76), in: .capsule).padding(7)
                }.clipShape(.rect(cornerRadius: PlayLogUI.coverRadius))
            Text(title).font(PlayLogUI.itemTitle).foregroundStyle(.primary).lineLimit(2)
            if !descriptionLine.isEmpty {
                Text(descriptionLine).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary).lineLimit(2)
            }
            if !extra.isEmpty { Text(extra).font(PlayLogUI.noteFont).foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        Group {
            if mode == "grid" && !size.isAccessibilitySize {
                tile
            } else {
                let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout(alignment: .center, spacing: PlayLogUI.small))
                layout {
                    art().frame(width: compact ? 72 : PlayLogUI.rowCoverWidth, height: compact ? 40 : PlayLogUI.rowCoverHeight)
                        .clipShape(.rect(cornerRadius: compact ? PlayLogUI.labelRadius : PlayLogUI.compactRadius))
                    summary
                }.padding(.vertical, compact ? 4 : 6)
                    .overlay(alignment: .bottom) {
                        Divider().padding(.leading, stacked ? 0 : (compact ? 82 : PlayLogUI.rowCoverWidth + PlayLogUI.small))
                    }
            }
        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}
