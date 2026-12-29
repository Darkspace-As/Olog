import SwiftUI
import Charts

struct StatGrid: View {
    let metrics: [(String, String)]
    var columns = 3
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading),
                                 count: size.isAccessibilitySize ? 1 : columns), alignment: .leading, spacing: 14) {
            ForEach(Array(metrics.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.0).font(PlayLogUI.secondaryFont).opacity(0.72)
                    Text(item.1).font(.headline.monospacedDigit()).minimumScaleFactor(0.76)
                }.accessibilityElement(children: .combine)
            }
        }
    }
}

struct PlayBars: View {
    let values: [PlayBreakdown]
    var time = true
    @State private var selected:Int?
    var body: some View {
        let peak = max(1, values.map(\.value).max() ?? 0)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(values.enumerated()),id:\.offset) { i,item in
                Button {selected=selected==i ? nil:i} label:{
                VStack(spacing: 5) {
                    HStack {
                        Text(item.title)
                        Spacer()
                        Text(time ? shortTime(item.value) : "\(item.value) 款").monospacedDigit()
                    }.font(PlayLogUI.secondaryFont)
                    ProgressView(value: Double(item.value), total: Double(peak))
                    if selected==i {
                        let total=values.reduce(0){$0+$1.value}
                        let share=Double(item.value)/Double(max(1,total))
                        Text((time ? "占所列时长 ":"占所列分类次数 ")+share.formatted(.percent.precision(.fractionLength(1))))
                            .font(.caption.bold()).frame(maxWidth:.infinity,alignment:.leading)
                    }
                }.frame(minHeight:38).contentShape(Rectangle()).accessibilityElement(children:.combine)
                }.buttonStyle(.plain)
            }
        }.gameSelection(selected).onChange(of:values.map(\.title)){_,_ in selected=nil}
    }
}

struct ActivityHeatmap: View {
    let days: [PlayDay]
    @Environment(\.playlogAccent) private var accent
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    private let calendar = Calendar.current

    var body: some View {
        let offset = days.first.map { (calendar.component(.weekday, from: $0.id) - calendar.firstWeekday + 7) % 7 } ?? 0
        let weeks = max(1, (days.count + offset + 6) / 7)
        let peak = max(1, days.map(\.seconds).max() ?? 0)
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 4) {
                ForEach(0..<weeks, id: \.self) { week in
                    VStack(spacing: 4) {
                        ForEach(0..<7, id: \.self) { weekday in
                            let i = week * 7 + weekday - offset
                            if days.indices.contains(i) {
                                let d = days[i]
                                let depth = sqrt(Double(d.seconds) / Double(peak))
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(d.seconds == 0 ? Color.secondary.opacity(0.1) : accent.opacity(0.22 + depth * 0.78))
                                    .aspectRatio(1, contentMode: .fit)
                                    .overlay {
                                        if differentiate && d.seconds > 0 { Circle().fill(.primary).padding(4) }
                                    }
                                    .accessibilityLabel(d.id.formatted(date: .abbreviated, time: .omitted) + "，" + shortTime(d.seconds))
                            } else {
                                Color.clear.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
            HStack(spacing: 4) {
                if let first = days.first, let last = days.last {
                    Text(first.id, format: .dateTime.month().day())
                    Text("–")
                    Text(last.id, format: .dateTime.month().day())
                }
                Spacer()
                Text("少")
                ForEach(1...4, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2).fill(accent.opacity(Double(i) / 4)).frame(width: 10, height: 10)
                }
                Text("多")
            }.font(PlayLogUI.noteFont).foregroundStyle(.secondary)
        }
    }
}

/// The selected angle is measured in the same seconds as the marks. Empty
/// slices are omitted without changing legend indices or color assignments.
struct PlayWheel: View {
    let parts:[PlayBreakdown]
    let ring:Bool
    @Environment(\.gameWidgetSize) private var density
    private var diameter:CGFloat {
        if density=="紧凑" {return 106}
        return density=="大号" ? 154:128
    }
    @State private var angle:Int?
    @Environment(\.playlogAccent) private var accent
    @Environment(\.dynamicTypeSize) private var size
    private var colors:[Color] { [accent,.orange,.cyan,.pink,.indigo,.purple] }
    private var total:Int {parts.reduce(0){$0 + $1.value}}
    private var selected:Int? {PlayBreakdown.selectedIndex(angle,in:parts)}
    private func share(_ part:PlayBreakdown)->String {
        let fraction=Double(part.value)/Double(max(1,total))
        return fraction>0 && fraction<0.01 ? "<1%" : fraction.formatted(.percent.precision(.fractionLength(0)))
    }
    private var dial:some View {
        ZStack {
            if total == 0 {
                Circle().strokeBorder(Color.primary.opacity(0.18),lineWidth:14)
            } else {
                Chart {
                    ForEach(Array(parts.enumerated()),id:\.offset) { i,part in
                        if part.value>0 {
                            SectorMark(angle:.value("秒",part.value),innerRadius:.ratio(ring ? 0.7:0),
                                       outerRadius:.ratio(selected == i ? 1.0:0.94),angularInset:1)
                                .foregroundStyle(colors[i % colors.count])
                                .accessibilityLabel(Text(part.title))
                                .accessibilityValue(Text(shortTime(part.value)+"，"+share(part)))
                        }
                    }
                }.chartAngleSelection(value:$angle)
                if ring {
                    let item=selected.map {parts[$0]}
                    VStack(spacing:1) {
                        Text(item.map{share($0)} ?? "合计").font(.caption.weight(.semibold))
                        Text(shortTime(item?.value ?? total)).font(.caption2.monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.65)
                    }.frame(width:74).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        }.frame(width:diameter,height:diameter)
    }
    private var legend:some View {
        VStack(spacing:2) {
            if total == 0 {Text("暂无游玩记录").font(PlayLogUI.secondaryFont)}
            ForEach(Array(parts.enumerated()),id:\.offset) { i,part in
                if part.value>0 {
                    Button {
                        angle = selected == i ? nil : parts.prefix(i).reduce(0){$0 + $1.value} + part.value/2
                    } label: {
                        HStack(spacing:5) {
                            Circle().fill(colors[i % colors.count]).frame(width:8,height:8)
                            Text(part.title).lineLimit(size.isAccessibilitySize ? 3:1)
                            Spacer(minLength:0)
                            Text(shortTime(part.value)).monospacedDigit().layoutPriority(1)
                        }.font(.caption.weight(selected == i ? .bold:.regular))
                            .padding(.vertical,4).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(part.title)
                     .accessibilityValue(shortTime(part.value)+"，"+share(part))
                     .accessibilityAddTraits(selected == i ? .isSelected:[])
                }
            }
        }
    }
    var body:some View {
        let axis = size >= .xxLarge || density=="大号" ? AnyLayout(VStackLayout(spacing:10)) : AnyLayout(HStackLayout(spacing:14))
        axis {dial;legend}
            .onChange(of:parts.map(\.value)) {_,_ in angle=nil}
            .onChange(of:parts.map(\.title)) {_,_ in angle=nil}
    }
}

/// The chart belongs to the content surface. Only its controls use glass.
struct HomeChartSurface:ViewModifier {
    func body(content:Content)->some View {
        content.foregroundStyle(.primary).modifier(PlayLogCard())
    }
}

private struct HomeDayStrip:View {
    let days:[PlayDay]
    @Binding var focus:Date?
    @Environment(\.playlogAccent) private var accent
    var body:some View {
        let maximum=max(1,days.map(\.seconds).max() ?? 0)
        let selected=days.first{$0.id==focus}
        VStack(spacing:PlayLogUI.tiny) {
            HStack {
                Text("近七天").font(PlayLogUI.itemTitle)
                Spacer()
                if let selected {
                    Button {focus=nil} label:{
                        HStack(spacing:4) {
                            Text(selected.id,format:.dateTime.month().day())
                            Text(shortTime(selected.seconds)).monospacedDigit()
                            Image(systemName:"xmark.circle.fill")
                        }.font(PlayLogUI.secondaryFont)
                    }.buttonStyle(.plain).foregroundStyle(accent).accessibilityLabel("取消日期筛选")
                } else {
                    Text(shortTime(days.reduce(0){$0+$1.seconds})).font(PlayLogUI.columnFont).foregroundStyle(.secondary)
                }
            }
            HStack(spacing:0) {
                ForEach(days) { day in
                    let active=focus==day.id
                    Button {focus=active ? nil:day.id} label:{
                        VStack(spacing:3) {
                            Capsule().fill(day.seconds==0 ? Color.secondary.opacity(0.24):accent)
                                .frame(width:14,height:3+21*CGFloat(day.seconds)/CGFloat(maximum))
                                .frame(height:24,alignment:.bottom)
                            Text(day.id,format:.dateTime.day()).font(PlayLogUI.columnFont)
                        }.frame(maxWidth:.infinity,minHeight:PlayLogUI.touchTarget)
                         .background(active ? accent.opacity(0.15):.clear,in:.rect(cornerRadius:PlayLogUI.segmentRadius))
                         .opacity(active || focus==nil ? 1:0.53).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                     .accessibilityLabel(day.id.formatted(date:.abbreviated,time:.omitted)+" "+shortTime(day.seconds))
                     .accessibilityIdentifier(day.id==days.last?.id ? "home.trend.today":"home.trend.day")
                     .accessibilityAddTraits(active ? .isSelected:[])
                }
            }
        }.gameSelection(focus)
    }
}

struct HomeHero: View {
    @Environment(\.dynamicTypeSize) private var type
    enum Mode: String, CaseIterable { case number = "数字", vertical = "柱形图", horizontal = "条形图", pie = "饼图", ring = "环形图" }
    @AppStorage private var mode: Mode
    @AppStorage private var weekly: Bool
    @Environment(\.playlogAccent) private var accent
    let data: HomeSnapshot
    let message: String
    let showReport:(@MainActor ()->Void)?
    @Binding var focus:Date?
    init(data: HomeSnapshot, scope: String, message: String, focus:Binding<Date?>, showReport:(@MainActor ()->Void)?=nil) {
        self._focus=focus
        self.showReport=showReport
        self.data = data
        self.message = message == "本机档案" ? "":message
        _mode = AppStorage(wrappedValue: Mode.vertical, "playlog.hero.chart." + scope)
        _weekly = AppStorage(wrappedValue: data.today.seconds==0 && data.week.seconds>0, "playlog.hero.week." + scope)
    }
    private var period: HomePeriod { weekly ? data.week : data.today }
    private var buckets: [PlayBreakdown] {
        if !weekly { return data.today.hours }
        let cal = Calendar.current
        let anchor = data.days.last?.id ?? .now
        guard let start = cal.dateInterval(of: .weekOfYear, for: anchor)?.start else { return [] }
        return (0..<7).compactMap { i in
            guard let d = cal.date(byAdding: .day, value: i, to: start) else { return nil }
            return PlayBreakdown(title: d.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier:"zh_Hans_CN"))), value: data.days.first { $0.id == d }?.seconds ?? 0)
        }
    }
    private var portions: [PlayBreakdown] {
        let ranks = period.ranking
        var parts = ranks.prefix(5).map { PlayBreakdown(title: $0.title, value: $0.seconds) }
        if ranks.count > 5 { parts.append(PlayBreakdown(title: "其他", value: ranks.dropFirst(5).reduce(0) { $0 + $1.seconds })) }
        return parts
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.gameWidgetSize) private var density
    @State private var selection:String?
    @State private var chartWidth:CGFloat=1
    private var bright: Color { accent }
    private var vertical: some View {
        let bars = buckets
        let peak = CGFloat(max(1, bars.map(\.value).max() ?? 0))
        return HStack(alignment: .bottom, spacing: 3) {
            ForEach(Array(bars.enumerated()), id: \.offset) { _, bar in
                Button {selection=selection==bar.title ? nil:bar.title} label:{
                VStack(spacing: 5) {
                    Text(bar.value>0 ? (bar.value<60 ? "<1分":"\(bar.value / 60)分"):"")
                        .font(.caption2.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.62)
                    RoundedRectangle(cornerRadius:2).fill((bar.value == 0 ? Color.primary.opacity(0.22) : bright).gradient)
                        .frame(maxWidth:28).frame(height: 3 + CGFloat(density=="大号" ? 94:(density=="紧凑" ? 36:55)) * CGFloat(bar.value) / peak)
                    Text(weekly ? bar.title:String(bar.title.prefix(2))).font(.caption2.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
                }.frame(maxWidth:.infinity,minHeight:44,alignment:.bottom).contentShape(Rectangle())
                }.buttonStyle(.plain).opacity(selection==nil || selection==bar.title ? 1:0.55)
                    .accessibilityElement(children: .ignore).accessibilityLabel(bar.title + "，" + shortTime(bar.value))
            }
        }.onGeometryChange(for:CGFloat.self) {$0.size.width} action:{chartWidth=max(1,$0)}
         .simultaneousGesture(DragGesture(minimumDistance:8).onChanged { value in
            guard abs(value.translation.width)>abs(value.translation.height),!bars.isEmpty else {return}
            let i=Int(max(0,min(1,value.location.x/chartWidth))*CGFloat(bars.count))
            selection=bars[min(i,bars.count-1)].title
         })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: PlayLogUI.tight) {
            HStack {
                DashboardSwitch(second:$weekly,labels:["今日","本周"],name:"home.period").frame(maxWidth:156)
                Spacer()
                if let showReport {
                    Button(action:showReport) {
                        Label("游玩统计",systemImage:"chart.xyaxis.line")
                            .labelStyle(.iconOnly).homeChartControl()
                    }.buttonStyle(.plain).accessibilityIdentifier("today.statistics")
                }
                HomeChartMenu(mode:$mode,identifier:"home.chart")
            }
            HStack(alignment:.bottom,spacing:10) {
                VStack(alignment:.leading,spacing:4) {
                    Text(shortTime(period.seconds)).gameNumber(period.seconds)
                        .font(PlayLogUI.largeValue)
                        .minimumScaleFactor(0.68).lineLimit(1).monospacedDigit()
                    Text("\(period.games.count) 款游戏  ·  \(period.sessions) 场"+(message.isEmpty ? "":"  ·  "+message))
                        .font(PlayLogUI.secondaryFont).foregroundStyle(Color.secondary)
                }
                Spacer(minLength:0)
                if mode == .vertical && type < .xxLarge {vertical.frame(maxWidth:215)} else {
                let samples=Array((period.games.isEmpty ? data.library:period.games).prefix(3))
                HStack(spacing:4) {
                    ForEach(samples) {game in
                        GameCover(title:game.row.title,source:game.row.cover ?? "",steam:game.row.platform=="Steam" ? Int(game.row.appId ?? ""):nil,shape:.poster)
                            .frame(width:38,height:55).clipShape(.rect(cornerRadius:4))
                    }
                }.accessibilityHidden(true)
                }
            }
            if weekly && (data.priorWeekSeconds>0 || data.week.seconds>0) {
                let delta=data.week.seconds-data.priorWeekSeconds
                let comparison=delta==0 ? "持平":(delta>0 ? "多 ":"少 ")+shortTime(abs(delta))
                Text(data.priorWeekSeconds==0 ? "上周同期暂无记录":"比上周同期"+comparison).font(.subheadline.weight(.medium))
            }
            switch mode {
            case .vertical:
                if type >= .xxLarge {vertical}
                if let bar=buckets.first(where:{$0.title==selection}) {
                    Text(bar.title+"  ·  "+shortTime(bar.value)).font(.caption.bold().monospacedDigit())
                }
            case .horizontal: PlayBars(values: buckets).tint(bright)
            case .pie, .ring: PlayWheel(parts:portions,ring:mode == .ring)
            case .number: EmptyView()
            }
            if let leader=period.ranking.first,leader.seconds>0,mode == .vertical || mode == .horizontal {
                HStack {
                    Image(systemName:"crown.fill").foregroundStyle(.orange)
                    Text(leader.title).lineLimit(1)
                    Spacer()
                    Text(shortTime(leader.seconds)).monospacedDigit()
                }.font(.caption.bold())
            }
            Divider()
            HomeDayStrip(days:Array(data.days.suffix(7)),focus:$focus)
            if data.played>0 && density != "紧凑" {
                Divider().overlay(Color.secondary.opacity(0.34))
                HStack(spacing:6) {
                    Label("\(data.monthActive) 天活跃",systemImage:"calendar")
                    Spacer(minLength:2)
                    Label("\(data.streak) 天连续",systemImage:"flame.fill")
                    Spacer(minLength:2)
                    Label("\(data.played) 款玩过",systemImage:"gamecontroller.fill")
                }.font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.72)
            }
        }.modifier(HomeChartSurface())
        .gameSelection(selection).gameSelection(weekly)
        .onChange(of:weekly){_,_ in selection=nil}
        .onChange(of:mode){_,_ in selection=nil}
        .animation(reduceMotion ? nil:GameMotion.selection,value:weekly)
        .animation(reduceMotion ? nil:GameMotion.selection,value:mode)
    }
}

struct GoalCard: View {
    let seconds: Int
    let scope: String
    @AppStorage private var minutes: Int
    init(seconds: Int, scope: String) {
        self.seconds = seconds
        self.scope = scope
        _minutes = AppStorage(wrappedValue: 60, "playlog.goal." + scope)
    }
    var body: some View {
        let target = min(1440, max(1, minutes)) * 60
        PlayLogRootLink {
            GoalEditor(scope: scope, initial: target / 60)
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("今日目标", systemImage: "target").font(PlayLogUI.sectionTitle)
                    Spacer()
                    Text(seconds >= target ? "已达成" : "\(seconds * 100 / target)%").foregroundStyle(Color.accentColor)
                    Image(systemName: "pencil").foregroundStyle(.secondary)
                }
                GeometryReader { box in
                    RoundedRectangle(cornerRadius:3).fill(Color.secondary.opacity(0.12)).overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius:3).fill(LinearGradient(colors: [.accentColor, .mint], startPoint: .leading, endPoint: .trailing))
                            .frame(width: box.size.width * min(1, CGFloat(seconds) / CGFloat(target)))
                    }
                }.frame(height: 10)
                Text(shortTime(seconds) + " / " + shortTime(target)).font(.subheadline.monospacedDigit())
            }.modifier(PlayLogCard())
        }.buttonStyle(.plain)
    }
}

private struct GoalEditor: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage private var minutes: Int
    @State private var draft: Int
    init(scope: String, initial: Int) {
        _minutes = AppStorage(wrappedValue: 60, "playlog.goal." + scope)
        _draft = State(initialValue: initial)
    }
    var body: some View {
        Form {
            Section("每日游玩时长") {
                Stepper(shortTime(draft * 60), value: $draft, in: 1...1440, step: 5)
                Picker("小时", selection: Binding(get: { draft / 60 }, set: { draft = min(1440, max(1, $0 * 60 + draft % 60)) })) {
                    ForEach(0...24, id: \.self) { Text("\($0) 小时").tag($0) }
                }
                Picker("分钟", selection: Binding(get: { draft % 60 }, set: { draft = max(1, draft / 60 * 60 + $0) })) {
                    ForEach(0..<60, id: \.self) { Text("\($0) 分").tag($0) }
                }.disabled(draft == 1440)
            }
        }.modifier(PlayLogPageChrome(title: "今日目标"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("保存") { minutes = draft; dismiss() } } }
    }
}

private extension View {
    func homeChartControl()->some View {
        font(.subheadline.bold()).frame(width:44,height:PlayLogUI.compactHeight)
            .glassEffect(.regular.interactive(),in:.capsule)
            .frame(height:44).contentShape(Rectangle())
    }
}

struct HomeChartMenu:View {
    @Binding var mode:HomeHero.Mode
    let identifier:String
    private var symbol:String {
        switch mode {
        case .number:return "number"
        case .vertical:return "chart.bar.fill"
        case .horizontal:return "chart.bar.xaxis"
        case .pie:return "chart.pie.fill"
        case .ring:return "circle.dashed"
        }
    }
    var body:some View {
        Menu {
            Picker("表现形式",selection:$mode) {
                ForEach(HomeHero.Mode.allCases,id:\.self){item in Text(item.rawValue).tag(item)}
            }
        } label:{
            Image(systemName:symbol).homeChartControl()
        }.buttonStyle(.plain).accessibilityLabel("表现形式").accessibilityValue(mode.rawValue).accessibilityIdentifier(identifier)
    }
}
