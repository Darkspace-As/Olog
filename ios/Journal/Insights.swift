import SwiftUI
import Charts

struct WeeklySummary: View {
    @Environment(\.playlogLayout) private var layout
    @Environment(\.playlogAccent) private var accent
    let rows: [Session]
    let message: String
    var body: some View {
        let days = daily(rows,count:7)
        let peak = max(1,days.map(\.seconds).max() ?? 1)
        VStack(alignment:.leading,spacing:layout.dashboard ? PlayLogUI.tight : PlayLogUI.small) {
            ViewThatFits(in:.horizontal) {
                HStack {
                    Text("今日游玩").font(PlayLogUI.itemTitle)
                    Spacer()
                    Text(message).font(PlayLogUI.secondaryFont).foregroundStyle(layout.heroSecondary)
                }
                VStack(alignment:.leading,spacing:4) {
                    Text("今日游玩").font(PlayLogUI.itemTitle)
                    Text(message).font(PlayLogUI.secondaryFont).foregroundStyle(layout.heroSecondary)
                }
            }
            Text(shortTime(days.last?.seconds ?? 0))
                .font(.system(size:layout.dashboard ? 29 : 34,weight:.bold,design:layout == .focus ? .default : .rounded)).minimumScaleFactor(0.65).lineLimit(1)
            HStack(alignment:.bottom,spacing:10) {
                ForEach(days) { day in
                    VStack(spacing:6) {
                        RoundedRectangle(cornerRadius:layout.dashboard ? 3 : 7).fill(layout.neutralHero ? accent.opacity(Calendar.current.isDateInToday(day.id) ? 1 : 0.35) : (Calendar.current.isDateInToday(day.id) ? Color.mint : Color.white.opacity(0.43)))
                            .frame(height:5+54*CGFloat(day.seconds)/CGFloat(peak))
                        Text(day.id,format:.dateTime.weekday(.narrow)).font(PlayLogUI.secondaryFont)
                    }.accessibilityLabel("\(day.id.formatted(date:.abbreviated,time:.omitted))，\(day.seconds/60) 分钟")
                }
            }
        }.foregroundStyle(layout.heroInk)
    }
}

struct ActivityCalendar: View {
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.playlogAccent) private var accent
    let rows: [Session]
    @Binding var selected: Date
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @State private var showDatePicker = false
    @State private var draftDate = Date.now

    private let weekdays = ["一","二","三","四","五","六","日"]

    private func move(months: Int, calendar: Calendar, today: Date) {
        guard let month = calendar.dateInterval(of:.month,for:selected),
              let next = calendar.date(byAdding:.month,value:months,to:month.start),
              next <= today else { return }
        selected = next
    }

    var body: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for:.now)
        let month = ActivityMonth(rows:rows,selected:selected,calendar:cal)
        let currentMonth = cal.isDate(selected,equalTo:today,toGranularity:.month)
        let sum=month.days.reduce(0){$0+$1.seconds}
        let peak=max(1,month.days.map(\.seconds).max() ?? 0)
        VStack(alignment:.leading,spacing:4) {
            HStack {
                Button { move(months:-1,calendar:cal,today:today) } label: {
                    Image(systemName:"chevron.left").frame(minWidth:44,minHeight:44)
                }.buttonStyle(.plain).accessibilityLabel("上个月").accessibilityIdentifier("footprint.previousMonth")
                Spacer(minLength:0)
                Button {
                    draftDate=min(selected,today)
                    showDatePicker=true
                } label: {
                    Label(selected.formatted(.dateTime.year().month(.wide)),systemImage:"calendar")
                        .font(PlayLogUI.sectionTitle).foregroundStyle(accent)
                }.buttonStyle(.plain).accessibilityIdentifier("footprint.chooseDate")
                Spacer(minLength:0)
                Button { move(months:1,calendar:cal,today:today) } label: {
                    Image(systemName:"chevron.right").frame(minWidth:44,minHeight:44)
                }.buttonStyle(.plain).disabled(currentMonth).accessibilityLabel("下个月")
                    .accessibilityIdentifier("footprint.nextMonth")
            }
            HStack(alignment:.firstTextBaseline) {
                Text(shortTime(sum)).font(.system(.headline,design:.rounded,weight:.bold)).monospacedDigit()
                Spacer(minLength:4)
                Label("\(month.days.filter{$0.seconds>0}.count) 天活跃",systemImage:"flame.fill")
                    .font(.caption.bold()).foregroundStyle(accent).padding(.horizontal,10).padding(.vertical,6)
                    .background(accent.opacity(0.1),in:RoundedRectangle(cornerRadius:6))
            }
            // A small fixed grid instead of a nested lazy grid and native date
            // picker in the List cell. Each cell has a unique absolute index.
            HStack(spacing:4) {
                ForEach(weekdays,id:\.self) { day in
                    Text(day).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                        .frame(maxWidth:.infinity)
                }
            }
            ForEach(0..<month.weekCount,id:\.self) { week in
                HStack(spacing:4) {
                    ForEach(0..<7,id:\.self) { column in
                        if let day = month.day(at:week*7+column) {
                            Button { selected = day.id } label: {
                                Text(String(cal.component(.day,from:day.id))).font(.caption.bold())
                                    .frame(maxWidth:.infinity,minHeight:type.isAccessibilitySize ? 44 : 30)
                                    .background(accent.opacity(day.seconds == 0 ? 0.05 : 0.12+0.43*sqrt(Double(day.seconds)/Double(peak))),in:.rect(cornerRadius:8))
                                    .overlay(RoundedRectangle(cornerRadius:8).stroke(cal.isDate(day.id,inSameDayAs:selected) ? accent : .clear,lineWidth:2))
                                    .overlay(alignment:.top) {
                                        if differentiate && day.seconds>0 {
                                            Capsule().fill(accent).frame(width:6+14*CGFloat(day.seconds)/CGFloat(peak),height:2).padding(.top,2)
                                        }
                                    }
                                    .overlay(alignment:.bottom) {
                                        if month.events.contains(day.id) {
                                            Circle().fill(accent).frame(width:4,height:4).padding(.bottom,2)
                                        }
                                    }
                            }.buttonStyle(.plain).disabled(day.id > today)
                                .accessibilityAddTraits(cal.isDate(day.id,inSameDayAs:selected) ? .isSelected:[])
                                .accessibilityValue(shortTime(day.seconds)+(month.events.contains(day.id) ? "，有入库或成就记录":""))
                                .accessibilityLabel(day.id.formatted(date:.complete,time:.omitted))
                        } else {
                            Color.clear.frame(maxWidth:.infinity,minHeight:type.isAccessibilitySize ? 44 : 30).accessibilityHidden(true)
                        }
                    }
                }
            }
        }.padding(.vertical,2)
            .sheet(isPresented:$showDatePicker) {
                NavigationStack {
                    Form {
                        DatePicker("查看日期",selection:$draftDate,in:...today,displayedComponents:.date)
                            .datePickerStyle(.graphical)
                    }.navigationTitle("选择日期").navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement:.cancellationAction) { Button("取消"){showDatePicker=false} }
                            ToolbarItem(placement:.confirmationAction) {
                                Button("确定"){selected=cal.startOfDay(for:min(draftDate,today));showDatePicker=false}
                            }
                        }
                }
            }
    }
}

struct UsageBar: Identifiable {
    let id: Date
    let stop: Date
    let seconds: Int
    let active: Int
    var label: String { id.formatted(.dateTime.month(.twoDigits).day(.twoDigits)) }
}

func shortTime(_ seconds: Int) -> String {
    if seconds > 0 && seconds < 60 { return "不足 1 分" }
    return "\(seconds/3600) 小时 \(seconds%3600/60) 分"
}

/// Calculate each game's union of play intervals once, not inside the sort
/// comparator or again for every label. Equal totals have stable identity order.
struct ReportRanking:Identifiable {
    let id:String
    let title:String
    let rows:[Session]
    let seconds:Int
    let platforms:String
    static func make(_ groups:[String:[Session]],identity:GameIdentity)->[Self] {
        groups.compactMap { key,values -> Self? in
            let rows=values.filter(\.countsAsPlay)
            guard !rows.isEmpty else {return nil}
            return Self(id:key,title:identity.title(rows),rows:rows.sorted{$0.start>$1.start},
                seconds:playedSeconds(rows),platforms:Set(rows.map(\.platform)).sorted().joined(separator:" · "))
        }.sorted{$0.seconds==$1.seconds ? $0.id<$1.id : $0.seconds>$1.seconds}
    }
}

struct UsageReportInput:Equatable {
    let rows:[Session],identityRows:[Session]
    let links:[GameGroup]
    let range:Int
    let focus:Date?
    let platform:String
    let anchor:Date
    let calendar:Calendar
    private func bars(_ filtered: [Session]) -> [UsageBar] {
        let days = daily(filtered,count:range,ending:anchor,calendar:calendar)
        let width = max(1,range == 7 ? 1 : (range + 5) / 6)
        return stride(from:0,to:days.count,by:width).compactMap { i in
            let group = days[i..<min(days.count,i+width)]
            guard let first = group.first, let last = group.last,
                  let stop = calendar.date(byAdding:.day,value:1,to:last.id) else { return nil }
            return UsageBar(id:first.id,stop:stop,seconds:group.reduce(0){$0+$1.seconds},
                            active:group.filter{$0.seconds>0}.count)
        }
    }

    private func clipped(_ filtered: [Session], _ chart: [UsageBar]) -> [Session] {
        guard let first = chart.first, let last = chart.last else { return [] }
        let start = Int(first.id.timeIntervalSince1970)
        let stop = Int(last.stop.timeIntervalSince1970)
        return filtered.compactMap { item in
            var value = item
            value.start = max(start,item.start)
            value.end = min(stop,item.end)
            return value.end > value.start ? value : nil
        }
    }

    func sameChart(as other:UsageReportInput)->Bool {
        rows==other.rows && range==other.range && platform==other.platform &&
        anchor==other.anchor && calendar==other.calendar
    }
    func result()->UsageReportResult {
        let filtered=rows.filter{$0.countsAsPlay && (platform.isEmpty || $0.platform==platform)}
        let chart=bars(filtered)
        let subset=focus==nil ? chart:chart.filter{$0.id==focus}
        let sessions=clipped(filtered,subset)
        let identity=GameIdentity(identityRows.isEmpty ? rows:identityRows,links:links)
        let ranking=ReportRanking.make(identity.groups(sessions),identity:identity)
        var previous=[String:Int]()
        if let start=subset.first?.id,let stop=subset.last?.stop,
           let span=calendar.dateComponents([.day],from:start,to:stop).day,span>0,
           let before=calendar.date(byAdding:.day,value: -span,to:start) {
            let interval=UsageBar(id:before,stop:start,seconds:0,active:0)
            let past=ReportRanking.make(identity.groups(clipped(filtered,[interval])),identity:identity)
            for (i,game) in past.enumerated() {previous[game.id]=i+1}
        }
        return UsageReportResult(chart: chart, subset: subset, sessions: sessions.count, ranking: ranking,previous:previous,
                                 breakdown: ReportBreakdown(sessions, calendar: calendar))
    }
}
struct UsageReportResult {
    let chart:[UsageBar],subset:[UsageBar]
    let sessions:Int
    let ranking:[ReportRanking]
    let previous:[String:Int]
    let breakdown: ReportBreakdown
}

struct ReportBreakdown {
    let hours, hourly, platforms, weekdays: [PlayBreakdown]
    let longest: Int
    init(_ rows: [Session], calendar: Calendar) {
        hourly = PlayBreakdown.times(rows,calendar:calendar,hourly:true)
        let slots=hourly
        hours = (0..<6).map { part in
            let start=part*4
            return PlayBreakdown(title:String(format:"%02d–%02d",start,start+4),value:slots[start..<(start+4)].reduce(0){$0+$1.value})
        }
        let end=rows.map(\.end).max() ?? 0
        let anchor=Date(timeIntervalSince1970:Double(end-1))
        let start=rows.map(\.date).min() ?? anchor
        let count=calendar.dateComponents([.day],from:calendar.startOfDay(for:start),to:anchor).day ?? 0
        var totals=Array(repeating:0,count:7)
        for d in daily(rows,count:min(366,max(0,count)+1),ending:anchor,calendar:calendar) {
            totals[(calendar.component(.weekday,from:d.id)+5)%7]+=d.seconds
        }
        weekdays=["周一","周二","周三","周四","周五","周六","周日"].enumerated().map{PlayBreakdown(title:$0.element,value:totals[$0.offset])}
        platforms = PlayBreakdown.sorted(Dictionary(grouping: rows, by: \.platform).mapValues { playedSeconds($0) })
        longest = rows.map { $0.end - $0.start }.max() ?? 0
    }
}

struct RankLabel: View {
    let rank: ReportRanking
    let peak: Int
    var body: some View {
        HStack(spacing: 12) {
            if let row = rank.rows.first {
                HomeCover(row: row).frame(width: 90).clipShape(.rect(cornerRadius: 9))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(rank.title).font(PlayLogUI.itemTitle).lineLimit(2)
                Text(rank.platforms + " · \(rank.rows.count) 场 · " + shortTime(rank.seconds))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                ProgressView(value: Double(rank.seconds), total: Double(max(peak, 1)))
            }
        }.padding(.vertical, 4)
    }
}

struct PlayReport: View {
    @Environment(\.playlogAccent) private var accent
    @EnvironmentObject private var versionGroups: GameGroupsModel
    let rows: [Session]
    var identityRows: [Session] = []
    var fixedWeek=false
    @State private var range = 7
    @State private var focus: Date?
    @State private var platform = ""
    @State private var anchor = Date.now

    @State private var loaded:UsageReportInput?
    @State private var result:UsageReportResult?
    private var input:UsageReportInput {
        UsageReportInput(rows:rows,identityRows:identityRows,links:versionGroups.snapshot.groups,
                         range:range,focus:focus,platform:platform,anchor:anchor,calendar:.current)
    }

    private func chartView(_ chart: [UsageBar]) -> some View {
        let peak = CGFloat(max(1,chart.map(\.seconds).max() ?? 1))
        return HStack(alignment:.bottom,spacing:5) {
            ForEach(chart) { bar in
                Button {
                    focus = focus == bar.id ? nil : bar.id
                } label: {
                    VStack(spacing:7) {
                        Spacer(minLength:0)
                        RoundedRectangle(cornerRadius:7)
                            .fill(focus == bar.id ? Color.mint : accent.opacity(focus == nil ? 0.86 : 0.32))
                            .frame(height:4+92*CGFloat(bar.seconds)/peak)
                        Text(bar.label).font(PlayLogUI.noteFont).lineLimit(1).minimumScaleFactor(0.65)
                    }.frame(maxWidth:.infinity).contentShape(Rectangle())
                }.buttonStyle(.plain)
                 .accessibilityLabel(bar.label+"起，"+shortTime(bar.seconds))
            }
        }.frame(height:124)
    }

    var body: some View {
        let target=input
        let value=loaded==target ? result:nil
        let chart=value?.chart ?? ((loaded.map{target.sameChart(as:$0)} == true) ? result?.chart ?? [] : [])
        let subset=value?.subset ?? []
        let ranking=value?.ranking ?? []
        List {
            Section {
                if !fixedWeek {
                    Picker("统计范围",selection:$range) {
                        ForEach([7,30,90,180,365],id:\.self) { Text("\($0)天").tag($0) }
                    }.pickerStyle(.segmented).onChange(of:range) { _,_ in focus = nil }
                }
                Picker("平台",selection:$platform) {
                    Text("全部平台").tag("")
                    ForEach(Set(rows.map(\.platform)).sorted(),id:\.self) { Text($0).tag($0) }
                }
            }
            Section {
                if value == nil {
                    GameLoadingLine("正在整理游玩记录").frame(maxWidth:.infinity,alignment:.center)
                    if !chart.isEmpty {chartView(chart)}
                }else{
                VStack(alignment:.leading,spacing:10) {
                    if let first = subset.first, let last = subset.last {
                        Text(first.label+" – "+last.stop.addingTimeInterval(-1).formatted(.dateTime.month(.twoDigits).day(.twoDigits)))
                            .font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                    }
                    Text(shortTime(subset.reduce(0){$0+$1.seconds})).font(.largeTitle.bold()).minimumScaleFactor(0.65)
                    Text("\(subset.reduce(0){$0+$1.active}) 天活跃 · \(ranking.count) 款游戏 · \(value?.sessions ?? 0) 场")
                        .font(PlayLogUI.bodyFont).foregroundStyle(.secondary)
                    chartView(chart)
                }.padding(.vertical,PlayLogUI.tight)
                }
            } footer: {
                Text("每柱最多 \(range == 7 ? 1 : (range + 5)/6) 天。轻点查看，再点取消。重叠时段只计一次。")
            }
            if let value, value.sessions > 0 {
                let total = subset.reduce(0) { $0 + $1.seconds }
                let active = subset.reduce(0) { $0 + $1.active }
                Section("时间分配") {
                    StatGrid(metrics: [("活跃日均", shortTime(total / max(1, active))),
                                       ("场均净时长", shortTime(total / value.sessions)),
                                       ("最长单场", shortTime(value.breakdown.longest))])
                    PlayRhythm(data:value.breakdown)
                }
                Section("平台时长") { PlayBars(values: value.breakdown.platforms) }
                Section("类型分布") { GenreBars(ranking: ranking) }
            }
            Section("游戏排行") {
                if value != nil && ranking.isEmpty { Text("这段时间没有游玩记录").foregroundStyle(.secondary) }
                ForEach(Array(ranking.enumerated()),id:\.element.id) { index,rank in
                    let games = rank.rows
                    let title = rank.title
                    NavigationLink {
                        List {
                            LabeledContent("区间时长",value:shortTime(rank.seconds))
                            ForEach(games) { item in
                                VStack(alignment:.leading,spacing:5) {
                                    Text(item.platform+" · "+item.device).bold()
                                    Text(item.date.formatted()+" · "+duration([item])).font(PlayLogUI.secondaryFont)
                                    if let note = item.note,!note.isEmpty { Text(note).foregroundStyle(.secondary) }
                                }
                            }
                        }.navigationTitle(title).toolbar(.hidden,for:.tabBar)
                    } label: {
                        VStack(alignment:.leading,spacing:5) {
                            if let value {
                                RankChange(position:index+1,previous:value.previous[rank.id],hasHistory:!value.previous.isEmpty)
                            }
                            RankLabel(rank: rank, peak: ranking.first?.seconds ?? 0)
                        }
                    }
                }
            }
        }.navigationTitle(fixedWeek ? "我的七天":"游玩统计").navigationBarTitleDisplayMode(.inline).toolbar(.hidden,for:.tabBar)
         .task(id:target) {
             let worker=Task.detached(priority:.userInitiated){target.result()}
             let next=await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
             guard !Task.isCancelled,target==input else {return}
             loaded=target;result=next
         }
    }
}

struct AnnualReportInput:Equatable {
    let rows:[Session],identityRows:[Session]
    let links:[GameGroup]
    let profiles:[PersonalProfile]
    let year:Int
    let calendar:Calendar
    func result()->AnnualReportResult {
        let start=calendar.date(from:DateComponents(year:year,month:1,day:1)) ?? .now
        let stop=calendar.date(byAdding:.year,value:1,to:start) ?? start
        let a=Int(start.timeIntervalSince1970),b=Int(stop.timeIntervalSince1970)
        let count=calendar.dateComponents([.day],from:start,to:stop).day ?? 365
        let days=daily(rows,count:count,ending:stop.addingTimeInterval(-1),calendar:calendar)
        var months=Array(repeating:0,count:12)
        for day in days {
            let index=calendar.component(.month,from:day.id)-1
            if months.indices.contains(index) {months[index]+=day.seconds}
        }
        let clipped=rows.filter(\.countsAsPlay).compactMap{row -> Session? in
            var r=row;r.start=max(a,row.start);r.end=min(b,row.end)
            return r.end>r.start ? r:nil
        }
        let identity=GameIdentity(identityRows,links:links)
        let ranking=ReportRanking.make(identity.groups(clipped),identity:identity)
        let profileIDs=Set(identityRows.map{PersonalIdentity($0)})
        let completions=profiles.filter{profileIDs.contains($0.identity)}.reduce(0){count,profile in
            count+profile.completionDates.filter{$0>=a && $0<b}.count
        }
        let streak=days.reduce((current:0,best:0)){acc,day in let current=day.seconds>0 ? acc.current+1:0;return (current,max(acc.best,current))}.best
        let prior = Set(rows.filter { $0.countsAsPlay && $0.start < a }.map { identity.key($0) })
        let first = ranking.filter { !prior.contains($0.id) }.count
        let statuses = YearStatus(plays: rows, catalogue: RecordingChoice.catalog(identityRows),
                                  profiles: profiles, identity: identity, start: a, end: b)
        return AnnualReportResult(days:days,months:months,ranking:ranking,seconds:days.reduce(0){$0+$1.seconds},
            active:days.filter{$0.seconds>0}.count,sessions:clipped.count,completions:completions,
            streak:streak,longest:clipped.map{$0.end-$0.start}.max() ?? 0,
            first: first, dropped: statuses.dropped.count, finished: statuses.finished.count, breakdown: ReportBreakdown(clipped, calendar: calendar))
    }
}
struct AnnualReportResult {
    let days:[PlayDay],months:[Int],ranking:[ReportRanking]
    let seconds:Int,active:Int,sessions:Int,completions:Int,streak:Int,longest:Int
    let first, dropped, finished: Int
    let breakdown: ReportBreakdown
}

private struct YearCalendar: View {
    var root=false
    let days: [PlayDay]
    let rows:[Session]
    @Environment(\.playlogAccent) private var accent
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    private func block(_ month: Int, _ dates: [PlayDay], peak: Int) -> some View {
        let cal = Calendar.current
        let gap = dates.first.map { (cal.component(.weekday, from: $0.id) - cal.firstWeekday + 7) % 7 } ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(month) 月").font(.caption.bold())
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                ForEach(0..<42, id: \.self) { index in
                    if dates.indices.contains(index - gap) {
                        let day = dates[index - gap]
                        let amount = sqrt(Double(day.seconds) / Double(peak))
                        RoundedRectangle(cornerRadius: 2)
                            .fill(day.seconds == 0 ? Color.secondary.opacity(0.12) : accent.opacity(0.25 + 0.75 * amount))
                            .aspectRatio(1, contentMode: .fit)
                            .overlay {
                                if differentiate && day.seconds > 0 { Circle().fill(.primary).padding(2) }
                            }
                            .accessibilityLabel(day.id.formatted(date: .abbreviated, time: .omitted) + "，" + shortTime(day.seconds))
                    } else { Color.clear.aspectRatio(1, contentMode: .fit).accessibilityHidden(true) }
                }
            }
        }
    }

    var body: some View {
        let groups = Dictionary(grouping: days) { Calendar.current.component(.month, from: $0.id) }
        let peak = max(1, days.map(\.seconds).max() ?? 0)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 80, maximum: 140), spacing: 14)], alignment: .leading, spacing: 14) {
            ForEach(1...12, id: \.self) { month in
                let dates=groups[month] ?? []
                Group {
                    if root {
                        PlayLogRootLink {MonthDrillDown(rows:rows,dates:dates)} label:{
                            block(month,dates,peak:peak).contentShape(Rectangle())
                        }
                    } else {
                        NavigationLink {MonthDrillDown(rows:rows,dates:dates)} label:{
                            block(month,dates,peak:peak).contentShape(Rectangle())
                        }
                    }
                }.buttonStyle(.plain).accessibilityLabel("\(month) 月，"+shortTime(dates.reduce(0){$0+$1.seconds}))
            }
        }
    }
}

struct AnnualPlayReport: View {
    @Environment(\.playlogAccent) private var accent
    @Environment(\.playlogLayout) private var layout
    @EnvironmentObject private var versionGroups: GameGroupsModel
    @EnvironmentObject private var personal: PlayerJournalModel
    let rows: [Session]
    let identityRows: [Session]
    let scope: ActivityScope
    @State private var year = Calendar.current.component(.year, from: .now)
    @State private var loaded: AnnualReportInput?
    @State private var result: AnnualReportResult?
    private let calendar = Calendar.current
    private var input: AnnualReportInput {
        AnnualReportInput(rows: rows, identityRows: identityRows, links: versionGroups.snapshot.groups,
                          profiles: personal.profiles, year: year, calendar: calendar)
    }

    private var years: some View {
        HStack {
            Button { year -= 1 } label: { Label("上一年", systemImage: "chevron.left").frame(width: 44, height: 44) }
                .disabled(year <= 1970)
            Spacer()
            Text(String(year) + " 年").font(PlayLogUI.pageTitle).monospacedDigit()
            Spacer()
            Button { year += 1 } label: { Label("下一年", systemImage: "chevron.right").frame(width: 44, height: 44) }
                .disabled(year >= calendar.component(.year, from: .now))
        }.labelStyle(.iconOnly).buttonStyle(.borderless)
    }

    private func highlights(_ value: AnnualReportResult) -> some View {
        let peak = CGFloat(max(1, value.months.max() ?? 0))
        return VStack(alignment: .leading, spacing: 16) {
            Text("全年游玩").font(PlayLogUI.itemTitle)
            Rectangle().fill(layout.heroInk.opacity(0.32)).frame(maxWidth: .infinity).frame(height: 1)
            Text(shortTime(value.seconds)).font(.largeTitle.bold()).monospacedDigit().minimumScaleFactor(0.65)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(0..<12, id: \.self) { i in
                    let n = value.months[i]
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(n == 0 ? layout.heroInk.opacity(0.2) : (layout.neutralHero ? accent : Color.mint))
                            .frame(height: 4 + 76 * CGFloat(n) / peak)
                        Text(String(i + 1)).font(PlayLogUI.noteFont).lineLimit(1).minimumScaleFactor(0.6)
                    }.frame(maxWidth: .infinity).accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(i + 1) 月，" + shortTime(n))
                }
            }
            StatGrid(metrics: [("活跃天数", "\(value.active) 天"), ("游戏", "\(value.ranking.count) 款"), ("场次", "\(value.sessions) 场"),
                               ("首次记录", "\(value.first) 款"), ("老游戏", "\(value.ranking.count - value.first) 款"), ("通关", "\(value.finished) 款"),
                               ("最长连续", "\(value.streak) 天"), ("最长单场", shortTime(value.longest)), ("现已弃坑", "\(value.dropped) 款")])
        }.foregroundStyle(layout.heroInk).modifier(PlayLogCard(hero: true))
    }

    private func wall(_ ranking: [ReportRanking]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 82), spacing: 3)], spacing: 3) {
            ForEach(ranking.prefix(15)) { rank in
                if let row = rank.rows.first {
                    HomeCover(row: row)
                        .overlay(alignment: .bottomTrailing) {
                            Text(shortTime(rank.seconds)).font(.caption2.bold()).foregroundStyle(.white)
                                .padding(3).background(.black.opacity(0.66), in:RoundedRectangle(cornerRadius:6)).padding(3)
                        }.accessibilityLabel(rank.title + "，" + shortTime(rank.seconds))
                }
            }
        }.clipShape(.rect(cornerRadius: 8))
    }

    @ViewBuilder private func sections(_ value: AnnualReportResult) -> some View {
        highlights(value).modifier(PlayLogModuleRow())
        if !value.ranking.isEmpty { Section("年度游戏拼图") { wall(value.ranking) } }
        Section {
            AchievementPanel(rows: identityRows, scope: scope, year: year)
            LabeledContent("个人档案通关次数", value: "\(value.completions) 次")
        }
        Section("年度游戏排行 · \(value.ranking.count) 款") {
            if value.ranking.isEmpty { Text("今年没有游玩记录").foregroundStyle(.secondary) }
            ForEach(value.ranking) { rank in
                RankLabel(rank: rank, peak: value.ranking.first?.seconds ?? 0)
            }
        }
        Section("活动日历") { YearCalendar(days: value.days,rows:rows) }
        if value.seconds > 0 {
            Section("平台时长") { PlayBars(values: value.breakdown.platforms) }
            Section("游玩习惯") { PlayRhythm(data:value.breakdown) }
            Section("游戏类型") { GenreBars(ranking: value.ranking) }
        }
    }

    var body: some View {
        let target = input
        let value = loaded == target ? result : nil
        List {
            years.modifier(PlayLogModuleRow())
            if let value { sections(value) }
            else { GameLoadingLine("正在整理年度活动") }
        }
        .modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title: "年度游戏报告"))
        .toolbar {
            if let value {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        AnnualCard(year: year, active: value.active, games: value.ranking.count, months: value.months,
                                   completions: value.finished, streak: value.streak)
                    } label: { Label("预览年度分享卡", systemImage: "square.and.arrow.up") }
                    .accessibilityIdentifier("annual.share")
                }
            }
        }
        .task(id: target) {
            let worker = Task.detached(priority: .userInitiated) { target.result() }
            let next = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, target == input else { return }
            loaded = target
            result = next
        }
    }
}

struct DayCoverSummary:View {
    let day:DayActivitySnapshot
    let date:Date
    @Environment(\.playlogAccent) private var accent
    @Environment(\.dynamicTypeSize) private var size
    var body:some View {
        let seconds=daily(day.plays,count:1,ending:date).first?.seconds ?? 0
        let active = !day.plays.isEmpty || !day.imports.isEmpty || !day.achievementNotes.isEmpty
        HStack(spacing:14) {
            VStack(alignment:.leading,spacing:5) {
                Text(Calendar.current.isDateInToday(date) ? "今天":date.formatted(.dateTime.month().day().weekday()))
                    .font(.caption.weight(.semibold)).foregroundStyle(accent)
                Text(!active ? "当天暂无活动":(day.plays.isEmpty ? "当天活动":shortTime(seconds))).font(PlayLogUI.sectionTitle)
                if active {
                    let counts=[day.plays.isEmpty ? nil:"\(day.plays.count) 场",
                                day.imports.isEmpty ? nil:"入库 \(day.imports.count) 款",
                                day.achievementNotes.isEmpty ? nil:"成就记录 \(day.achievementNotes.count) 条"]
                    Text(counts.compactMap{$0}.joined(separator:" · "))
                        .font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength:0)
            if !size.isAccessibilitySize {
                if let row=day.plays.first ?? day.imports.first {
                    GameCover(title:row.title,source:row.cover ?? "",steam:row.platform=="Steam" ? Int(row.appId ?? ""):nil,resolution:.thumbnail)
                        .frame(width:90,height:53).clipShape(.rect(cornerRadius:9))
                } else {
                    Image(systemName:"moon.stars.fill").font(.title3).foregroundStyle(accent)
                        .frame(width:42,height:42).background(accent.opacity(0.10),in:.circle)
                }
            }
        }.padding(.vertical,5)
    }
}

private struct MonthDrillDown:View {
    let rows:[Session],dates:[PlayDay]
    var body:some View {
        List {
            ForEach(dates.filter{$0.seconds>0}) { day in
                NavigationLink {
                    DayActivityPage(snapshot:DayActivitySnapshot(rows:rows,day:day.id),day:day.id)
                } label:{
                    LabeledContent(day.id.formatted(.dateTime.month().day().weekday()),value:shortTime(day.seconds))
                }
            }
        }.overlay {
            if !dates.contains(where:{$0.seconds>0}) {GameStateView("本月暂无场次",systemImage:"calendar")}
        }.navigationTitle(dates.first?.id.formatted(.dateTime.year().month()) ?? "游玩日历")
         .navigationBarTitleDisplayMode(.inline).toolbar(.hidden,for:.tabBar)
    }
}

private struct RankChange:View {
    let position:Int,previous:Int?,hasHistory:Bool
    var body:some View {
        HStack(spacing:8) {
            Text("第 \(position) 名").bold()
            if let previous {
                let delta=previous-position
                Label(delta==0 ? "与上期持平":"较上期 \(abs(delta)) 名",
                      systemImage:delta==0 ? "equal":(delta>0 ? "arrow.up":"arrow.down"))
                    .foregroundStyle(delta>0 ? Color.accentColor:Color.secondary)
                    .accessibilityLabel(delta==0 ? "与上期持平":(delta>0 ? "上升":"下降")+"\(abs(delta)) 名")
            } else if hasHistory {Text("本期上榜").foregroundStyle(.secondary)}
        }.font(.caption.monospacedDigit())
    }
}

private struct PlayRhythm:View {
    let data:ReportBreakdown
    @State private var days=false
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Picker("游玩习惯",selection:$days) {
                Text("时段").tag(false);Text("星期").tag(true)
            }.pickerStyle(.segmented)
            let values=days ? data.weekdays:data.hours
            if let peak=values.max(by:{$0.value<$1.value}),peak.value>0 {
                Text("最常游玩  "+peak.title+" · "+shortTime(peak.value)).font(PlayLogUI.itemTitle)
            }
            PlayBars(values:values).id(days)
        }.gameSelection(days)
    }
}

struct CareerEvents {
    struct Event:Identifiable {
        let id,title,detail,symbol:String
        let date:Date
    }
    struct Year:Identifiable {
        let id:Int,events:[Event]
    }
    let years:[Year]
    init(rows:[Session],links:[GameGroup],profiles:[PersonalProfile],calendar:Calendar) {
        let live=rows.filter{$0.deleted != true}
        let identity=GameIdentity(live,links:links)
        var entries=[Event]()
        let index=Dictionary(live.map{(PersonalIdentity($0),$0)},uniquingKeysWith:{a,_ in a})
        for (key,plays) in identity.groups(live.filter(\.countsAsPlay)) {
            guard let first=plays.min(by:{$0.start<$1.start}) else {continue}
            entries.append(Event(id:"play:"+key,title:identity.title(plays),detail:"首次记录游玩",symbol:"play.fill",date:first.date))
        }
        for profile in profiles {
            guard let row=index[profile.identity] else {continue}
            for time in profile.completionDates where time>0 {
                entries.append(Event(id:"done:"+row.id+"-\(time)",title:row.title,detail:"通关",symbol:"flag.checkered",date:Date(timeIntervalSince1970:Double(time))))
            }
            for goal in profile.challenges {
                guard let time=goal.doneAt,time>0 else {continue}
                entries.append(Event(id:"goal:"+row.id+"-"+goal.id,title:row.title,detail:goal.title,symbol:"trophy.fill",date:Date(timeIntervalSince1970:Double(time))))
            }
        }
        let byYear=Dictionary(grouping:entries){calendar.component(.year,from:$0.date)}
        years=byYear.keys.sorted(by:>).map{ year in
            let sorted=(byYear[year] ?? []).sorted{$0.date==$1.date ? $0.id<$1.id:$0.date>$1.date}
            return Year(id:year,events:sorted)
        }
    }
}

struct CareerTimeline:View {
    let rows:[Session],scope:ActivityScope
    @EnvironmentObject private var groups:GameGroupsModel
    @EnvironmentObject private var journal:PlayerJournalModel
    private struct Input:Equatable {
        let rows:[Session],links:[GameGroup],profiles:[PersonalProfile],calendar:Calendar
    }
    @State private var data:CareerEvents?
    var body:some View {
        let request=Input(rows:rows,links:groups.snapshot.groups,profiles:journal.profiles,calendar:.current)
        List {
            Section {
                NavigationLink {AnnualPlayReport(rows:rows,identityRows:rows,scope:scope)} label:{Label("年度游戏报告",systemImage:"calendar")}
                NavigationLink {PlayReport(rows:rows,identityRows:rows)} label:{Label("游玩统计",systemImage:"chart.bar.fill")}
            }
            if let data {
                if data.years.isEmpty {Text("暂无有日期的游玩或里程碑").foregroundStyle(.secondary)}
                ForEach(data.years) { year in
                    Section(String(year.id)+" 年") {
                        ForEach(year.events) { item in
                            NavigationLink {
                                DayActivityPage(snapshot:DayActivitySnapshot(rows:rows,day:item.date),day:item.date)
                            } label:{
                                HStack(spacing:12) {
                                    Image(systemName:item.symbol).foregroundStyle(Color.accentColor).frame(width:26)
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(item.title).font(PlayLogUI.sectionTitle)
                                        Text(item.detail).font(PlayLogUI.bodyFont).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(item.date,format:.dateTime.month().day()).font(.caption.monospacedDigit())
                                }
                            }
                        }
                    }
                }
            } else {ProgressView()}
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"生涯回顾"))
         .toolbar(.hidden,for:.tabBar)
         .task(id:request) {
             data=nil
             let worker=Task.detached(priority:.userInitiated) {
                 CareerEvents(rows:request.rows,links:request.links,profiles:request.profiles,calendar:request.calendar)
             }
             let result=await worker.value
             if !Task.isCancelled {data=result}
         }
    }
}

struct FootprintDashboard:View {
    let context:GameContext
    @Binding var selected:Date
    @State private var section="日历"
    @State private var range=FootprintRange()
    @EnvironmentObject private var groups:GameGroupsModel
    @EnvironmentObject private var journal:PlayerJournalModel
    private var calendar:Calendar {.current}
    @ViewBuilder private func dayContent(_ day:DayActivitySnapshot) ->some View {
        let events=day.timeline(on:selected)
        Section {
            ActivityCalendar(rows:context.rows,selected:$selected)
        }
        Section {
            PlayLogRootLink {DayActivityPage(snapshot:day,day:selected)} label:{
                DayCoverSummary(day:day,date:selected)
            }.accessibilityIdentifier("footprint.day")
            ForEach(Array(events.prefix(6).enumerated()),id:\.element.id) { index,event in
                PlayLogRootLink {DayActivityPage(snapshot:day,day:selected)} label:{
                    DayTimelineRow(event:event,first:index==0,last:index==min(6,events.count)-1)
                }
            }
            if events.count>6 {
                PlayLogRootLink {DayActivityPage(snapshot:day,day:selected)} label:{Text("全部活动")}
            }
        }
    }
    var body:some View {
        VStack(spacing:6) {
            Picker("踪迹视图",selection:$section) {
                ForEach(["日历","时间轴","生涯"],id:\.self) {Text($0).tag($0)}
            }.pickerStyle(.segmented).padding(.horizontal,PlayLogUI.pageMargin)
            .gameSelection(section)
            // Do not animate an outgoing List of live date controls over another
            // List while its charts are being inserted. Keep the picker native.
            List {
                if section=="时间轴" {
                    FootprintTimeline(rows:context.rows,selected:$selected,range:$range)
                } else {
                    if section=="日历" {
                        dayContent(DayActivitySnapshot(rows:context.rows,day:selected))
                    } else {
                        FootprintYear(context:context,links:groups.snapshot.groups,profiles:journal.profiles)
                    }
                    if let month=calendar.dateInterval(of:.month,for:section=="日历" ? selected:.now) {
                        FootprintRanking(context:context,month:month,links:groups.snapshot.groups)
                    }
                }
            }.modifier(PlayLogListChrome())
             .transaction(value:section) { $0.animation=nil }
        }.modifier(PlayLogPageSurface())
    }
}

private struct FootprintTimeline:View {
    let rows:[Session]
    @Binding var selected:Date
    @Binding var range:FootprintRange
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var days:[FootprintDay]?
    @State private var loaded:Input?
    private struct Input:Equatable {let rows:[Session],dates:ClosedRange<Date>,calendar:Calendar}

    private var dateRange:some View {
        let cal=Calendar.current
        let today=cal.startOfDay(for:.now)
        let start=Binding(get:{range.first},set:{range.setStart($0,calendar:cal)})
        let end=Binding(get:{range.last},set:{range.setEnd($0,today:today,calendar:cal)})
        let earliest=min(cal.startOfDay(for:Date(timeIntervalSince1970:0)),range.first)
        let layout=typeSize >= .xLarge ? AnyLayout(VStackLayout(spacing:4)):AnyLayout(HStackLayout(spacing:8))
        return layout {
            DatePicker("从",selection:start,in:earliest...range.last,displayedComponents:.date)
                .accessibilityIdentifier("footprint.from")
            DatePicker("至",selection:end,in:range.first...max(today,range.last),displayedComponents:.date)
                .accessibilityIdentifier("footprint.through")
        }.font(.footnote).datePickerStyle(.compact).controlSize(.small)
    }
    private var filters:some View {
        VStack(spacing:8) {
            Picker("范围",selection:$range.custom) {
                Text("按月").tag(false);Text("自选日期").tag(true)
            }.pickerStyle(.segmented).controlSize(.small).font(.footnote)
            if range.custom {
                dateRange
            } else {
                let cal=Calendar.current
                let month=cal.dateInterval(of:.month,for:selected)?.start ?? selected
                HStack {
                    Button {selected=cal.date(byAdding:.month,value:-1,to:month) ?? selected} label:{
                        Image(systemName:"chevron.left").frame(width:44,height:44)
                    }.accessibilityLabel("上个月")
                    Spacer()
                    Text(month,format:.dateTime.year().month(.wide)).font(.subheadline.weight(.medium))
                    Spacer()
                    Button {selected=cal.date(byAdding:.month,value:1,to:month) ?? selected} label:{
                        Image(systemName:"chevron.right").frame(width:44,height:44)
                    }.disabled(cal.isDate(month,equalTo:.now,toGranularity:.month)).accessibilityLabel("下个月")
                }.buttonStyle(.borderless)
            }
        }
    }
    var body:some View {
        let cal=Calendar.current
        let input=Input(rows:rows,dates:range.days(for:selected,calendar:cal),calendar:cal)
        Section {
            filters.task(id:input) {
                guard loaded != input else {return}
                let worker=Task.detached(priority:.userInitiated) {
                    FootprintDay.timeline(input.rows,from:input.dates.lowerBound,through:input.dates.upperBound,calendar:input.calendar)
                }
                let next=await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
                guard !Task.isCancelled else {return}
                days=next
                loaded=input
            }
        }
        if loaded==input,let days {
            if days.isEmpty {GameStateView("这段时间暂无记录",systemImage:"calendar")}
            ForEach(days) {day in
                Section {
                    PlayLogRootLink {DayActivityPage(snapshot:day.snapshot,day:day.id)} label:{
                        VStack(alignment:.leading,spacing:4) {
                            ForEach(Array(day.events.prefix(4).enumerated()),id:\.element.id) {i,event in
                                DayTimelineRow(event:event,first:i==0,last:i==min(4,day.events.count)-1,compact:true)
                            }
                            if day.events.count>4 {Text("全部 \(day.events.count) 项").font(PlayLogUI.secondaryFont)}
                        }
                    }
                } header:{Text(day.id,format:.dateTime.year().month().day().weekday())}
            }
        } else {ProgressView()}
    }
}

private struct FootprintRanking:View {
    let context:GameContext
    let month:DateInterval
    let links:[GameGroup]
    @State private var ranking=[ReportRanking]()
    private struct Input:Equatable {let rows:[Session],links:[GameGroup],month:DateInterval,cal:Calendar}
    var body:some View {
        let request=Input(rows:context.rows,links:links,month:month,cal:.current)
        Section {
            if ranking.isEmpty {Text("本月暂无游玩记录").foregroundStyle(.secondary)}
            ForEach(Array(ranking.prefix(5).enumerated()),id:\.element.id) { position,entry in
                if let row=entry.rows.first {
                    PlayLogRootLink {HomeGameDetail(row:row,context:context)} label:{
                        HStack(spacing:8) {
                            Text(String(position+1)).font(PlayLogUI.valueFont).foregroundStyle(position<3 ? Color.orange:Color.secondary)
                            RankLabel(rank:entry,peak:ranking.first?.seconds ?? 1)
                        }
                    }
                }
            }
            if ranking.count>5 {
                PlayLogRootLink {
                    HomeGameList(title:"月度排行",games:ranking.compactMap {rank in
                        rank.rows.first.map{HomeGame(row:$0,subtitle:shortTime(rank.seconds))}
                    },context:context)
                } label:{Text("全部排行")}
            }
        } header:{
            Text(Calendar.current.isDate(month.start,equalTo:.now,toGranularity:.month) ? "本月排行":
                 month.start.formatted(.dateTime.year().month())+"排行")
        }.task(id:request) {
            let worker=Task.detached(priority:.utility) {
                HomePeriod(request.rows,interval:request.month,identity:GameIdentity(request.rows,links:request.links),calendar:request.cal).ranking
            }
            let result=await worker.value
            if !Task.isCancelled {ranking=result}
        }
    }
}

/// A single year runs left to right. Keep month drill-down without turning
/// individual day-sized pixels into tiny tap targets.
private struct CareerHeatmap:View {
    let days:[PlayDay]
    let rows:[Session]
    @State private var picked:Date?
    @Environment(\.playlogAccent) private var accent
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    var body:some View {
        let calendar=Calendar.current
        let months=Dictionary(grouping:days){calendar.component(.month,from:$0.id)}
        let leading=days.first.map{(calendar.component(.weekday,from:$0.id)-calendar.firstWeekday+7)%7} ?? 0
        let columns=max(1,(leading+days.count+6)/7)
        let peak=Double(max(1,days.map(\.seconds).max() ?? 0))
        HStack(spacing:0) {
            ForEach(months.keys.sorted(),id:\.self) { month in
                let dates=months[month] ?? []
                PlayLogRootLink {MonthDrillDown(rows:rows,dates:dates)} label:{
                    VStack(spacing:4) {
                        Text(String(month)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.7)
                        Color.clear.frame(height:52)
                    }.frame(maxWidth:.infinity).contentShape(Rectangle())
                }.buttonStyle(.plain)
                 .accessibilityLabel("\(month) 月，"+shortTime(dates.reduce(0){$0+$1.seconds}))
            }
        }.overlay(alignment:.bottom) {
            Canvas {context,size in
                let width=size.width/CGFloat(columns)
                let height=size.height/7
                for (i,day) in days.enumerated() {
                    let cell=i+leading
                    let bounds=CGRect(x:CGFloat(cell/7)*width,y:CGFloat(cell%7)*height,
                                      width:width,height:height).insetBy(dx:0.6,dy:0.6)
                    let strength=sqrt(Double(day.seconds)/peak)
                    let color=day.seconds>0 ? accent.opacity(0.28+0.72*strength):Color.secondary.opacity(0.13)
                    context.fill(Path(roundedRect:bounds,cornerRadius:1),with:.color(color))
                    if differentiate && day.seconds>0 {
                        context.fill(Path(ellipseIn:bounds.insetBy(dx:1,dy:1)),with:.color(.primary))
                    }
                }
            }.frame(height:52).allowsHitTesting(false).accessibilityHidden(true)
        }.accessibilityIdentifier("career.heatmap")
        .overlay(alignment:.bottom) {
            GeometryReader { geo in
                Color.clear.contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { hit in
                        let column=Int(hit.location.x*CGFloat(columns)/max(1,geo.size.width))
                        let row=Int(hit.location.y*7/max(1,geo.size.height))
                        let i=column*7+row-leading
                        if (0..<7).contains(row),days.indices.contains(i),days[i].id <= Date.now {picked=days[i].id}
                    })
            }.frame(height:52).accessibilityHidden(true)
        }
        .sheet(item:Binding<PlayDay?>(get:{days.first{$0.id==picked}},set:{picked=$0?.id})) { day in
            NavigationStack {
                DayActivityPage(snapshot:DayActivitySnapshot(rows:rows,day:day.id),day:day.id)
                    .toolbar {ToolbarItem(placement:.confirmationAction){Button("完成"){picked=nil}}}
            }.presentationDetents([.medium,.large])
        }
    }
}

private struct FootprintYear:View {
    let context:GameContext
    let links:[GameGroup]
    let profiles:[PersonalProfile]
    @EnvironmentObject private var journal:PlayerJournalModel
    @Environment(\.playlogAccent) private var accent
    @State private var year=Calendar.current.component(.year,from:Date.now)
    @State private var annual:AnnualReportResult?
    @State private var loaded:AnnualReportInput?
    @State private var period:Int?
    @State private var selectedMonth:Int?
    @State private var previous:AnnualReportResult?
    @State private var dated:[CachedAchievement]=[]
    @State private var countedScope:ActivityScope?
    private func preferences(_ ranks:[ReportRanking])->[PlayBreakdown] {
        var values=Array(PlayBreakdown.genres(ranks,metadata:journal.metadata,catalogue:journal.catalogueGenres).prefix(6))
        for label in ["动作","冒险","角色扮演","策略","模拟","休闲"] where values.count<6 && !values.contains(where:{$0.title==label}) {
            values.append(PlayBreakdown(title:label,value:0))
        }
        return values
    }
    private func histogram(_ buckets:[PlayBreakdown])->some View {
        let peak=buckets.indices.max {buckets[$0].value<buckets[$1].value}
        let chosen=period.flatMap{buckets.indices.contains($0) ? $0:nil} ?? peak
        return VStack(spacing:6) {
            Chart(Array(buckets.enumerated()),id:\.offset) { hour,bar in
                BarMark(x:.value("小时",hour),y:.value("分钟",Double(bar.value)/60))
                    .cornerRadius(2).foregroundStyle(accent.opacity(chosen==hour ? 1:0.48))
                    .accessibilityLabel(Text(bar.title)).accessibilityValue(Text(shortTime(bar.value)))
            }.chartXScale(domain: -0.5...23.5)
                .chartXAxis {AxisMarks(values:[0,4,8,12,16,20,23])}
                .chartXSelection(value:$period).frame(height:124)
            if let chosen,buckets[chosen].value>0 {
                let label=buckets[chosen].title+" – "+String(format:"%02d:00",chosen+1)
                LabeledContent(label,value:shortTime(buckets[chosen].value)).font(PlayLogUI.columnFont)
            }
        }
    }
    private func monthly(_ data:AnnualReportResult)->some View {
        VStack(spacing:8) {
            Chart(Array(data.months.enumerated()),id:\.offset) { index,amount in
                BarMark(x:.value("月",index+1),y:.value("小时",Double(amount)/3600))
                    .cornerRadius(4).foregroundStyle(accent.opacity(selectedMonth==nil || selectedMonth==index+1 ? 1:0.36))
                    .accessibilityLabel(Text("\(index+1) 月")).accessibilityValue(Text(shortTime(amount)))
            }.chartXAxis {AxisMarks(values:Array(1...12))}
                .chartXSelection(value:$selectedMonth).frame(height:118)
            if let selectedMonth,(1...12).contains(selectedMonth) {
                PlayLogRootLink {MonthDrillDown(rows:context.rows,dates:data.days.filter{Calendar.current.component(.month,from:$0.id)==selectedMonth})}
                label:{LabeledContent("\(selectedMonth) 月",value:shortTime(data.months[selectedMonth-1]))}
            }
        }
    }
    private func unlocked(_ value:Int)->String {
        guard countedScope==context.scope else {return "未知"}
        let count=dated.reduce(0) { n,snapshot in
            n+snapshot.recent.filter {item in
                item.time>0 && Calendar.current.component(.year,from:Date(timeIntervalSince1970:Double(item.time)))==value
            }.count
        }
        return count>0 ? count.formatted():"未知"
    }
    private func comparison(_ current:AnnualReportResult,_ prior:AnnualReportResult)->some View {
        Grid(alignment:.leading,horizontalSpacing:12,verticalSpacing:9) {
            GridRow {Text("年度数据");Text(String(year));Text(String(year-1))}.foregroundStyle(.secondary)
            GridRow {Text("游玩时长");Text(shortTime(current.seconds));Text(shortTime(prior.seconds))}
            GridRow {Text("活跃天数");Text("\(current.active) 天");Text("\(prior.active) 天")}
            GridRow {Text("玩过游戏");Text("\(current.ranking.count) 款");Text("\(prior.ranking.count) 款")}
            GridRow {Text("已知解锁");Text(unlocked(year));Text(unlocked(year-1))}
        }.font(PlayLogUI.columnFont).frame(maxWidth:.infinity,alignment:.leading)
    }
    var body:some View {
        let rows=context.rows
        let request=AnnualReportInput(rows:rows,identityRows:rows,links:links,profiles:profiles,year:year,calendar:.current)
        Section {
            HStack(spacing:0) {
                Button {year-=1} label:{Image(systemName:"minus").frame(width:44,height:44)}
                    .disabled(year<=1970).accessibilityLabel("上一年")
                Text(String(year)+" 年").font(PlayLogUI.itemTitle).monospacedDigit()
                    .frame(maxWidth:.infinity).accessibilityIdentifier("career.year")
                Button {year+=1} label:{Image(systemName:"plus").frame(width:44,height:44)}
                    .disabled(year>=Calendar.current.component(.year,from:Date.now)).accessibilityLabel("下一年")
            }.buttonStyle(.borderless)
            .task(id:request) {
                guard loaded != request else {return}
                loaded=nil;annual=nil;period=nil;selectedMonth=nil;previous=nil
                let task=Task.detached(priority:.userInitiated){request.result()}
                let result=await withTaskCancellationHandler(operation:{await task.value},onCancel:{task.cancel()})
                guard !Task.isCancelled else {return}
                annual=result
                if request.year>1970 {
                    let prior=AnnualReportInput(rows:request.rows,identityRows:request.identityRows,links:request.links,
                        profiles:request.profiles,year:request.year-1,calendar:request.calendar)
                    let worker=Task.detached(priority:.utility){prior.result()}
                    let value=await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
                    guard !Task.isCancelled else {return}
                    previous=value
                }
                loaded=request
            }.task(id:context.scope) {
                let scope=context.scope
                guard scope.base != nil,let value=try? await journal.achievementCenter(expected:scope),!Task.isCancelled else {return}
                dated=value;countedScope=scope
            }
            if let annual {
                StatGrid(metrics:[("年度游玩",shortTime(annual.seconds)),("活跃天数","\(annual.active) 天"),("玩过游戏","\(annual.ranking.count) 款")])
            } else {ProgressView()}
        }
        if let annual {
            Section {AchievementPanel(rows:rows,scope:context.scope,year:year)}
            Section {
                CareerHeatmap(days:annual.days,rows:rows)
            } header:{
                HStack {
                    Text("活跃日历")
                    Spacer()
                    Text(String(annual.days.count)+" 天").monospacedDigit().accessibilityIdentifier("career.days")
                }.accessibilityElement(children:.contain)
            }
            Section("月度趋势") {monthly(annual)}
            Section("游戏偏好") {
                let values=preferences(annual.ranking)
                GenreRadar(values:values,ranking:annual.ranking)
                if values.allSatisfy({$0.value==0}) {Text("暂无可统计的游戏类型").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)}
            }
            Section("常玩时段") {histogram(annual.breakdown.hourly)}
            if !annual.ranking.isEmpty {
                Section("年度排行") {
                    ForEach(Array(annual.ranking.prefix(5).enumerated()),id:\.element.id) { index,item in
                        if let row=item.rows.first {
                            PlayLogRootLink(coverZoom:true) {HomeGameDetail(row:row,context:context)} label:{
                                HStack {Text(String(index+1)).font(PlayLogUI.valueFont);RankLabel(rank:item,peak:annual.ranking.first?.seconds ?? 1)}
                            }
                        }
                    }
                }
            }
            if let previous {Section("年度对比"){comparison(annual,previous)}}
            Section {
                PlayLogRootLink {
                    CareerAlbum(year:year,report:annual,scope:context.scope,rows:context.rows)
                } label:{Label("年度游戏回顾",systemImage:"rectangle.stack")}
            }
        }
    }
}


private struct CareerAlbum:View {
    let year:Int
    let report:AnnualReportResult
    let scope:ActivityScope
    let rows:[Session]
    @Environment(\.playlogAccent) private var accent
    @ViewBuilder private func page<Body:View>(_ title:String,@ViewBuilder content:()->Body)->some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                Text(String(year)+"  /  "+title).font(PlayLogUI.sectionTitle).foregroundStyle(accent)
                content()
            }.padding(20).frame(maxWidth:.infinity,alignment:.leading)
        }.padding(.bottom,46)
    }
    var body:some View {
        TabView {
            page("这一年") {
                if let row=report.ranking.first?.rows.first {
                    HomeCover(row:row).clipShape(.rect(cornerRadius:PlayLogUI.cardRadius))
                }
                Text(shortTime(report.seconds)).font(.largeTitle.bold().monospacedDigit())
                StatGrid(metrics:[("玩过","\(report.ranking.count) 款"),("首次记录","\(report.first) 款"),("通关","\(report.finished) 款")])
            }
            page("游玩节奏") {
                Text("\(report.active) 天活跃").font(.largeTitle.bold())
                Text("最长连续 \(report.streak) 天").foregroundStyle(.secondary)
                CareerHeatmap(days:report.days,rows:rows)
                PlayBars(values:Array(report.breakdown.hours))
            }
            page("常玩游戏") {
                ForEach(report.ranking.prefix(10)) { item in RankLabel(rank:item,peak:report.ranking.first?.seconds ?? 1) }
                if report.ranking.isEmpty {GameStateView("暂无游玩记录",systemImage:"gamecontroller")}
            }
            page("成就与纪念") {
                AchievementPanel(rows:rows,scope:scope,year:year)
                AnnualCard(year:year,active:report.active,games:report.ranking.count,months:report.months,
                           completions:report.finished,streak:report.streak,pageTitle:"年度游戏回顾")
            }
        }.tabViewStyle(.page(indexDisplayMode:.always)).indexViewStyle(.page(backgroundDisplayMode:.always))
            .modifier(PlayLogPageChrome(title:"年度游戏回顾")).modifier(PlayLogPageSurface())
    }
}
