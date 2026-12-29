import SwiftUI

// The tab bar provides selection, tint and scaling for native symbols.
enum NavigationGlyph: String, CaseIterable {
    // Keep the persisted library key so existing custom orders keep their position.
    case today, discover, library, profile

    var title: String {
        switch self {
        case .today: return "首页"
        case .discover: return "发现"
        case .library: return "踪迹"
        case .profile: return "我的"
        }
    }

    var symbol: String {
        switch self {
        case .today: return "house"
        case .discover: return "safari"
        case .library: return "calendar.badge.clock"
        case .profile: return "person.crop.circle"
        }
    }
}

extension NavigationGlyph {
    static let standard: [Self] = [.today,.discover,.library,.profile]
    static func ordered(_ value:String) -> [Self] {
        // Build 11 stored a separate footprint item. Keep the user's library position.
        let raw = value.split(separator:",", omittingEmptySubsequences:false)
        guard raw.filter({ $0 == "footprint" }).count <= 1 else {return standard}
        let active = raw.filter { $0 != "footprint" }
        let tabs = active.compactMap { Self(rawValue:String($0)) }
        guard tabs.count == active.count else {return standard}
        return tabs.count == allCases.count && Set(tabs) == Set(allCases) ? tabs : standard
    }

    static func moved(_ tab:Self,in value:String,by delta:Int)->String? {
        var order=ordered(value)
        guard delta == -1 || delta == 1,let index=order.firstIndex(of:tab),
              order.indices.contains(index+delta) else {return nil}
        order.swapAt(index,index+delta)
        return order.map(\.rawValue).joined(separator:",")
    }
}

extension NavigationGlyph {
    var label: some View { Label(title,systemImage:symbol) }
}

/// Only the first push from a tab root needs to enter the tracked path.
/// Its payload is an ephemeral view factory, never Codable or persisted.
/// Identity is independent of game/account values and remains stable for a link.
struct PlayLogRootRoute: Hashable {
    let id: UUID
    private let build: @MainActor () -> AnyView

    @MainActor init<Destination: View>(id: UUID = UUID(), @ViewBuilder destination: @escaping @MainActor () -> Destination) {
        self.id = id
        self.build = { AnyView(destination()) }
    }

    @MainActor func makeView() -> AnyView { build() }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A single rule, regardless of minimization preference. Subsequent native
/// view-destination links may be unrepresented in the value path; the first
/// route remains present until the entire pushed hierarchy has returned.
enum PlayLogTabPolicy {
    static func hidesTabBar(rootDepth: Int) -> Bool { rootDepth > 0 }
}

struct PlayLogTabVisibility: ViewModifier {
    let hidden: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.toolbarVisibility(hidden ? .hidden : .visible, for: .tabBar)
        } else {
            content.toolbar(hidden ? .hidden : .visible, for: .tabBar)
        }
    }
}

private struct CompactTabKey: EnvironmentKey { static let defaultValue:NavigationGlyph?=nil }
extension EnvironmentValues {
    var compactTabGlyph:NavigationGlyph? {
        get {self[CompactTabKey.self]}
        set {self[CompactTabKey.self]=newValue}
    }
}

struct PlayLogRootStack<Root: View>: View {
    @State private var path = NavigationPath()
    @Environment(\.compactTabGlyph) private var glyph
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityVoiceOverEnabled) private var reader
    @AppStorage("playlogTabMinimize") private var minimize=true
    @AppStorage("playlogTabLeading") private var leading=false
    @State private var folded=false
    private var enabled:Bool {
        leading && minimize && !reader && glyph != nil && UIDevice.current.userInterfaceIdiom == .phone
    }
    private var collapsed:Bool {enabled && path.isEmpty && folded}
    private func fold(_ next:Bool) {
        guard next != folded else {return}
        withAnimation(reduced ? nil:.snappy(duration:0.26)) {folded=next}
    }
    private let root: @MainActor (Binding<NavigationPath>) -> Root

    init(@ViewBuilder root: @escaping @MainActor (Binding<NavigationPath>) -> Root) { self.root = root }

    var body: some View {
        NavigationStack(path: $path) {
            root($path)
                .onScrollGeometryChange(for:Int.self) { geo in
                    guard geo.contentSize.height>geo.containerSize.height+72 else {return 0}
                    return Int(max(0,geo.contentOffset.y+geo.contentInsets.top)/24)
                } action:{old,new in
                    guard enabled,path.isEmpty else {return}
                    if new==0 || new<old {fold(false)}
                    else if new>=3 {fold(true)}
                }
                .overlay(alignment:.bottomLeading) {
                    if collapsed,let glyph {
                        Button {fold(false)} label:{
                            Image(systemName:glyph.symbol).font(.title3.bold()).frame(width:48,height:48)
                        }.buttonStyle(.glass).buttonBorderShape(.circle)
                         .accessibilityLabel("展开底部导航").accessibilityIdentifier("tabs.expand")
                         .padding(.leading,16).padding(.bottom,8)
                         .transition(.scale(scale:0.7,anchor:.bottomLeading).combined(with:.opacity))
                    }
                }
                .onDisappear {folded=false}
                .navigationDestination(for: PlayLogRootRoute.self) { route in
                    route.makeView().modifier(PlayLogTabVisibility(hidden: true))
                }
                .navigationDestination(for: GameHelpRoute.self) { route in
                    GameHelpDestination(route:route).modifier(PlayLogTabVisibility(hidden:true))
                }
                .navigationDestination(for: GameSettingsRoute.self) { route in
                    switch route {
                    case .help: PlayLogHelpCenter().modifier(PlayLogTabVisibility(hidden:true))
                    case .diagnostics: GameDiagnosticsPage().modifier(PlayLogTabVisibility(hidden:true))
                    }
                }
        }
        // The nearest ancestor managing the tab bar is the system TabView.
        // An explicit visible root restores the bar after native back/swipe.
        .modifier(PlayLogTabVisibility(hidden: PlayLogTabPolicy.hidesTabBar(rootDepth: path.count) || collapsed))
        .onChange(of:path.count) {_,_ in folded=false}
        .onChange(of:enabled) {_,_ in folded=false}
    }
}

/// Use this at TAB ROOTS only. Nested pages keep their original native links
/// and destination bindings, so the first path entry remains authoritative.
struct PlayLogRootLink<Destination: View, LinkLabel: View>: View {
    @Namespace private var transition
    @Environment(\.accessibilityReduceMotion) private var reduced
    private let coverZoom:Bool
    @State private var id = UUID()
    private let destination: @MainActor () -> Destination
    private let label: LinkLabel

    init(coverZoom:Bool=false,@ViewBuilder destination: @escaping @MainActor () -> Destination,
         @ViewBuilder label: () -> LinkLabel) {
        self.coverZoom=coverZoom
        self.destination = destination
        self.label = label()
    }

    var body: some View {
        if coverZoom && !reduced {
            let source=id, space=transition
            NavigationLink(value:PlayLogRootRoute(id:source) {
                destination().navigationTransition(.zoom(sourceID:source,in:space))
            }) {label.matchedTransitionSource(id:source,in:space)}
        } else {
            NavigationLink(value: PlayLogRootRoute(id: id, destination: destination)) { label }
        }
    }
}

/// Nested destinations do not install the root router. Each tile gets its
/// own namespace so an identical cover in a different rail cannot be reused.
struct GameArtworkLink<Destination:View,Tile:View>:View {
    @Namespace private var transition
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ViewBuilder let destination:()->Destination
    @ViewBuilder let label:()->Tile
    var body:some View {
        if reduced {
            NavigationLink(destination:destination,label:label)
        } else {
            NavigationLink {
                destination().navigationTransition(.zoom(sourceID:"cover",in:transition))
            } label:{
                label().matchedTransitionSource(id:"cover",in:transition)
            }
        }
    }
}

struct BottomBarSettings: View {
    @AppStorage("playlogTabMinimize") private var minimize=true
    @AppStorage("playlogTabLeading") private var leading=false
    @AppStorage("playlogTabOrder") private var raw = ""
    var body: some View {
        List {
            if UIDevice.current.userInterfaceIdiom == .phone {
                Section("滚动时") {
                    Toggle("收起到左下角",isOn:Binding(get:{leading && minimize},set:{ next in
                        leading=next
                        if next {minimize=true}
                    })).accessibilityIdentifier("tabs.leading")
                }
            }
            Section {
                let tabs=NavigationGlyph.ordered(raw)
                ForEach(tabs,id:\.self) { glyph in
                    glyph.label
                        .frame(minHeight:PlayLogUI.touchTarget)
                        .accessibilityValue("第 \((tabs.firstIndex(of:glyph) ?? 0)+1) 项，共 \(tabs.count) 项")
                        .accessibilityAdjustableAction { direction in
                            let delta:Int
                            switch direction {
                            case .increment: delta=1
                            case .decrement: delta = -1
                            @unknown default: return
                            }
                            if let result=NavigationGlyph.moved(glyph,in:raw,by:delta) { raw=result }
                        }
                }
                .onMove { offsets, destination in
                    var order = NavigationGlyph.ordered(raw)
                    order.move(fromOffsets:offsets,toOffset:destination)
                    raw = order.map(\.rawValue).joined(separator:",")
                }
            }
            Button("恢复默认顺序") { raw = "" }
        }.environment(\.editMode,.constant(.active))
         .modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"底部导航"))
    }
}
