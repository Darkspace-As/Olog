import SwiftUI

enum DiscoveryPreferences {
    static let defaults = "cn,hk,jp,tw,us,kr,ru,tr,ar,gb"
    static func regions(_ raw: String, current: String) -> [String] {
        var seen = Set<String>()
        let list = (raw.components(separatedBy: ",") + [current]).filter {
            SteamStore.regions[$0] != nil && seen.insert($0).inserted
        }
        return list.isEmpty ? ["cn"] : list
    }

    static func period(_ day: Date, weekly: Bool, calendar: Calendar = .current) -> Int {
        let date = weekly ? calendar.dateInterval(of: .weekOfYear, for: day)?.start ?? day : day
        let dayNumber = calendar.ordinality(of: .day, in: .era, for: date) ?? 0
        return weekly ? dayNumber / 7 : dayNumber
    }
}

struct DiscoverySettings: View {
    @AppStorage("steamRegion") private var current = "cn"
    @AppStorage("discovery.regions") private var list = DiscoveryPreferences.defaults
    @AppStorage("discovery.weekly") private var weekly = false
    private var codes: [String] { DiscoveryPreferences.regions(list, current: current) }
    var body: some View {
        List {
            Section("为你推荐") {
                Picker("推荐轮换", selection: $weekly) {
                    Text("每天").tag(false)
                    Text("每周").tag(true)
                }.pickerStyle(.segmented)
            }
            Section("常用 Steam 地区") {
                ForEach(codes, id: \.self) { code in
                    Button { current = code } label: {
                        HStack {
                            Text(SteamStore.regions[code] ?? code).foregroundStyle(.primary)
                            Spacer()
                            if current == code { Image(systemName: "checkmark").accessibilityLabel("当前地区") }
                        }.contentShape(Rectangle())
                    }
                }.onMove { offsets, index in
                    var updated = codes
                    updated.move(fromOffsets: offsets, toOffset: index)
                    list = updated.joined(separator: ",")
                }.onDelete { offsets in
                    var updated = codes
                    updated.remove(atOffsets: offsets)
                    guard let first = updated.first else { return }
                    if !updated.contains(current) { current = first }
                    list = updated.joined(separator: ",")
                }
            }
            NavigationLink { AddDiscoveryRegion(list: $list, current: current) } label: {
                Label("添加地区", systemImage: "plus.circle")
            }
        }.toolbar { EditButton() }
        .modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title: "发现设置"))
    }
}

private struct AddDiscoveryRegion: View {
    @Binding var list: String
    let current: String
    @State private var term = ""
    private var matches: [String] {
        let q = term.trimmingCharacters(in: .whitespacesAndNewlines)
        return SteamStore.regions.keys.filter { code in
            let aliases = ["cn":"国区 中国", "hk":"港区", "us":"美区", "jp":"日区","gb":"UK"]
            let title = [code, SteamStore.regions[code], aliases[code], Locale(identifier: "en_US").localizedString(forRegionCode: code.uppercased())]
            return q.isEmpty || title.compactMap { $0 }.joined(separator: " ").localizedCaseInsensitiveContains(q)
        }.sorted()
    }
    var body: some View {
        let active = DiscoveryPreferences.regions(list, current: current)
        List(matches, id: \.self) { code in
            Button { list = (active + [code]).joined(separator: ",") } label: {
                HStack {
                    Text(SteamStore.regions[code] ?? code).foregroundStyle(.primary)
                    Text(code.uppercased()).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: active.contains(code) ? "checkmark.circle.fill" : "plus.circle")
                }
            }.disabled(active.contains(code))
        }.overlay { if matches.isEmpty { GameStateView.search(text: term) } }
        .searchable(text: $term, prompt: "名称或地区代码")
        .modifier(PlayLogPageChrome(title: "添加地区"))
    }
}

/// The controls live outside the scrolling content. A second tap is still an action.
struct DiscoveryTabs: View {
    let titles: [String]
    @Binding var selection: String
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduced
    var unread = 0
    let scroll: () -> Void
    var body: some View {
        HStack(spacing: 2) {
            ForEach(titles, id: \.self) { title in
                let selected = selection == title
                Button {
                    withAnimation(reduced ? nil : .snappy) { selection = title }
                    scroll()
                } label: {
                    HStack(spacing: 5) {
                        Text(title).font(.subheadline.weight(selected ? .bold : .medium))
                        if title == "提醒", unread > 0 { Text(unread.formatted()).font(.caption.bold()).foregroundStyle(Color.accentColor) }
                    }.frame(maxWidth: .infinity, minHeight: 36)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius:PlayLogUI.segmentRadius).fill(Color.accentColor.opacity(0.15))
                                .matchedGeometryEffect(id: "active", in: highlight)
                        }
                    }
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(selected ? Color.primary : Color.secondary)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(4).glassEffect(.regular, in:RoundedRectangle(cornerRadius:PlayLogUI.controlRadius))
    }
}
