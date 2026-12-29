import SwiftUI

struct DiscoveryFilter: Equatable {
    var price = 0.0...100.0
    var discount = 0.0...100.0
    var rating = 0.0...10.0
    var release = "全部"
    var status = "全部"
    var genre = "全部"
    var chinese = false
    var hideOwned = false
    static let genres = ["全部","动作","冒险","射击","格斗","街机","模拟","解谜","体育","策略","竞速","角色扮演","独立","合作","恐怖","生存","开放世界","休闲"]
    static let statuses = ["全部","免费","付费","原价","折扣","追踪史低"]
    static var years: [String] {
        let now = Calendar(identifier: .gregorian).component(.year, from: .now)
        return ["全部","即将推出"] + stride(from: now, through: 2020, by: -1).map { String($0) } + ["2010年代","2000年代","2000年前"]
    }
    // Use local currency units, with finer control near zero.
    static func units(_ step: Double, region: String) -> Int {
        let scale = ["kr","id","vn","cl","co"].contains(region) ? 1000 : ["jp","ru","kz","in","tw","th","ph","mx","tr"].contains(region) ? 10 : 1
        return Int(step + step * step / 5) * scale
    }
    func allows(price amount: Int?, discount percent: Int?, region: String, low: Bool) -> Bool {
        if price != 0...100 {
            guard let amount, amount >= Self.units(price.lowerBound, region: region) * 100,
                  price.upperBound == 100 || amount <= Self.units(price.upperBound, region: region) * 100 else { return false }
        }
        if discount != 0...100 {
            guard amount != nil || percent != nil, discount.contains(Double(percent ?? 0)) else { return false }
        }
        switch status {
        case "免费": return amount == 0
        case "付费": return (amount ?? 0) > 0
        case "原价": return (amount ?? 0) > 0 && (percent ?? 0) == 0
        case "折扣": return (percent ?? 0) > 0
        case "追踪史低": return low
        default: return true
        }
    }
    func matches(_ item: StoreItem, owned: Set<Int>, region: String) -> Bool {
        if hideOwned && owned.contains(item.id) { return false }
        guard allows(price: item.discoveryAmount, discount: item.displayDiscount, region: region, low: item.trackedLow) else { return false }
        if rating != 0...10 {
            guard let positive = item.searchPositivePercent, rating.contains(Double(positive) / 10) else { return false }
        }
        if chinese && item.supportsChinese != true { return false }
        if genre != "全部" && !(item.searchTags + item.genres).contains(genre) { return false }
        if release == "全部" { return true }
        if release == "即将推出" { return item.comingSoon == true }
        guard let year = item.searchYear else { return false }
        switch release {
        case "2010年代": return (2010...2019).contains(year)
        case "2000年代": return (2000...2009).contains(year)
        case "2000年前": return year < 2000
        default: return year == Int(release)
        }
    }
}

extension StoreItem {
    var discoveryAmount: Int? {
        if let amount { return amount == 0 && price == nil && comingSoon == true ? nil : amount }
        guard let price else { return nil }
        if ["免费","免费游玩","free","free to play","免费开玩"].contains(price.lowercased()) { return 0 }
        return nil
    }
    var remaining: String? {
        guard displayDiscount != nil, let saleEnd else { return nil }
        let seconds = Double(saleEnd) - Date.now.timeIntervalSince1970
        guard seconds > 0 else { return nil }
        return seconds < 86400 ? "剩余 \(Int(ceil(seconds / 3600))) 小时" : "剩余 \(Int(ceil(seconds / 86400))) 天"
    }
}

struct DiscoveryChip: View {
    let title: String
    let active: Bool
    var icon = "chevron.down"
    var body: some View {
        HStack(spacing: 5) {
            Text(title).lineLimit(1)
            Image(systemName: icon).font(.caption2.weight(.semibold))
        }.font(.caption.weight(.medium)).fixedSize()
        .padding(.horizontal, 10).padding(.vertical, 7)
        .foregroundStyle(active ? Color.white : .primary)
        .background(active ? Color.accentColor : Color.secondary.opacity(0.11), in: RoundedRectangle(cornerRadius: 9))
        .frame(minHeight: 40).contentShape(Rectangle())
    }
}

struct DiscoveryFilterBar: View {
    @Binding var filter: DiscoveryFilter
    let region: String
    var console = false
    @State private var editing = false
    private var statuses: [String] { console ? Array(DiscoveryFilter.statuses.dropLast()) : DiscoveryFilter.statuses }
    private func menu(_ title: String, _ options: [String], _ value: Binding<String>) -> some View {
        Menu {
            Picker(title, selection: value) {
                ForEach(options, id: \.self) { Text($0).tag($0) }
            }
        } label: {
            DiscoveryChip(title: value.wrappedValue == "全部" ? title : value.wrappedValue, active: value.wrappedValue != "全部")
        }
    }
    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    menu("价格状态", statuses, $filter.status)
                    if !console { menu("游戏类型", DiscoveryFilter.genres, $filter.genre) }
                    Button { editing = true } label: { DiscoveryChip(title: "价格", active: filter.price != 0...100) }
                    Button { editing = true } label: { DiscoveryChip(title: "折扣区间", active: filter.discount != 0...100) }
                    if !console {
                        Button { editing = true } label: { DiscoveryChip(title: "评分", active: filter.rating != 0...10) }
                        Button { filter.chinese.toggle() } label: { DiscoveryChip(title: "简体中文", active: filter.chinese, icon: "character.bubble") }
                    }
                    Button { filter.hideOwned.toggle() } label: { DiscoveryChip(title: "隐藏已入库", active: filter.hideOwned, icon: "books.vertical") }
                }
            }
            Divider().frame(height: 18)
            Button { editing = true } label: {
                DiscoveryChip(title: "筛选", active: filter != DiscoveryFilter(), icon: "line.3.horizontal.decrease")
            }.accessibilityIdentifier("discover.filter")
        }.buttonStyle(.plain)
        .sheet(isPresented: $editing) {
            DiscoveryFilterSheet(draft: filter, region: region, console: console, statuses: statuses) { filter = $0 }
                .presentationDragIndicator(.visible)
        }
    }
}

private struct DiscoveryFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: DiscoveryFilter
    let region: String
    let console: Bool
    let statuses: [String]
    let apply: (DiscoveryFilter) -> Void

    private func choices(_ title: String, _ options: [String], _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(PlayLogUI.itemTitle).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 9)], spacing: 9) {
                ForEach(options, id: \.self) { option in
                    let chosen = value.wrappedValue == option
                    Button { value.wrappedValue = option } label: {
                        Text(option).font(.subheadline.weight(chosen ? .semibold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 39)
                            .foregroundStyle(chosen ? Color.white : .primary)
                            .background(chosen ? Color.accentColor : Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            Text("全部筛选").font(PlayLogUI.sectionTitle).padding()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    DiscoveryRange(title: "价格 · " + (SteamStore.regions[region] ?? region), range: $draft.price, maximum: 100, step: 1) {
                        $0 == 100 ? "无上限" : $0 == 0 ? "免费" : DiscoveryFilter.units($0, region: region).formatted()
                    }
                    DiscoveryRange(title: "折扣区间", range: $draft.discount, maximum: 100, step: 1) {
                        $0 == 0 ? "无折扣" : "减 \(Int($0))%"
                    }
                    if !console {
                        DiscoveryRange(title: "评分 · Steam 好评率折算", range: $draft.rating, maximum: 10, step: 0.1) {
                            $0.formatted(.number.precision(.fractionLength(1))) + " 分"
                        }
                        choices("发布时间", DiscoveryFilter.years, $draft.release)
                    }
                    choices("价格状态", statuses, $draft.status)
                    if draft.status == "追踪史低" { Text("仅统计该地区已收藏游戏的同币种追踪记录。").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary) }
                    if !console {
                        choices("游戏类型", DiscoveryFilter.genres, $draft.genre)
                        Toggle("支持简体中文", isOn: $draft.chinese)
                    }
                    Toggle("隐藏已入库", isOn: $draft.hideOwned)
                }.padding()
            }
            HStack {
                Button { draft = DiscoveryFilter() } label: { Text("重置").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                Button { apply(draft); dismiss() } label: { Text("确定").bold().frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
            }.controlSize(.large).padding(10).modifier(PlayLogActionSurface())
        }.padding(.top, 8)
    }
}

private struct DiscoveryRange: View {
    let title: String
    @Binding var range: ClosedRange<Double>
    let maximum: Double
    let step: Double
    let label: (Double) -> String
    @State private var lower: Bool?
    private func set(_ proposed: Double, low: Bool) {
        let value = ((proposed / step).rounded() * step * 10).rounded() / 10
        if low { range = max(0, min(value, range.upperBound))...range.upperBound }
        else { range = range.lowerBound...min(maximum, max(value, range.lowerBound)) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(PlayLogUI.itemTitle).foregroundStyle(.secondary)
            HStack {
                Text(label(range.lowerBound))
                Spacer()
                Text(label(range.upperBound))
            }.font(.caption.monospacedDigit())
            GeometryReader { geo in
                let width = max(1, geo.size.width - 28)
                let x = 14 + CGFloat(range.lowerBound / maximum) * width
                let y = 14 + CGFloat(range.upperBound / maximum) * width
                ZStack(alignment: .leading) {
                    Capsule().fill(.secondary.opacity(0.18)).frame(height: 4).padding(.horizontal, 14)
                    Capsule().fill(Color.accentColor).frame(width: y - x, height: 4).offset(x: x)
                    ForEach([true,false], id: \.self) { low in
                        let value = low ? range.lowerBound : range.upperBound
                        Circle().fill(Color(uiColor: .systemBackground)).overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
                            .frame(width: 26, height: 26).shadow(color: .black.opacity(0.1), radius: 3)
                            .offset(x: (low ? x : y) - 13)
                            .accessibilityElement().accessibilityLabel(title + (low ? "下限" : "上限")).accessibilityValue(label(value))
                            .accessibilityAdjustableAction { direction in
                                set(value + (direction == .increment ? step : -step), low: low)
                            }
                    }
                }.frame(height: 44).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2).onChanged { drag in
                    let v = Double((drag.location.x - 14) / width) * maximum
                    let low = lower ?? (x == y ? drag.translation.width < 0 : drag.startLocation.x < (x + y) / 2)
                    lower = low
                    set(v, low: low)
                }.onEnded { _ in lower = nil })
            }.frame(height: 44)
        }
    }
}
