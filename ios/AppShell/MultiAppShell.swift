import SwiftUI
import UIKit

/// Keep one hosting controller per opened module. UIKit-backed tab bars can
/// still appear in accessibility queries when their SwiftUI parent is hidden,
/// so only attach the selected controller to the window. The coordinator
/// retains the inactive controller and its SwiftUI navigation state.
@MainActor private struct ModuleSurface<Content: View>: UIViewControllerRepresentable {
    let content: Content
    let visible: Bool

    func makeCoordinator() -> UIHostingController<Content> {
        UIHostingController(rootView: content)
    }

    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ container: UIViewController, context: Context) {
        let child = context.coordinator
        child.rootView = content
        if visible {
            guard child.parent == nil else { return }
            container.addChild(child)
            child.view.frame = container.view.bounds
            child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.view.addSubview(child.view)
            child.didMove(toParent: container)
        } else if child.parent === container {
            Self.detach(child)
        }
    }

    static func dismantleUIViewController(_ container: UIViewController,
                                         coordinator: UIHostingController<Content>) {
        if coordinator.parent === container { detach(coordinator) }
    }

    private static func detach(_ child: UIViewController) {
        child.willMove(toParent: nil)
        child.view.removeFromSuperview()
        child.removeFromParent()
    }
}

/// Home belongs to the window, never to the set of backed-up or synced apps.
private enum ShellDestination: Hashable {
    case home
    case app(ModuleID)

    var key: String {
        switch self {
        case .home: return "home"
        case .app(let id): return id.rawValue
        }
    }
}

private extension ShellPreferences {
    var orderedModules: [ModuleDescriptor] {
        order.compactMap { key in ModuleDescriptor.installed.first { $0.id.rawValue == key } }
    }
    var visibleModules: [ModuleDescriptor] { orderedModules.filter { enabled($0.id) } }
}

private extension ModuleDescriptor {
    var color: Color {
        switch id {
        case .games: return .blue
        case .books: return .orange
        case .film: return .indigo
        case .music: return .pink
        }
    }
}

/// Each instance owns the anchor at its actual tap location, including Settings.
@MainActor private struct ShellSwitcher: View {
    let current: ShellDestination
    let preferences: ShellPreferences
    let open: (ShellDestination) -> Void
    @State private var presented = false
    @State private var pending: ShellDestination?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        Button {
            pending = nil
            presented = true
        } label: {
            Label("切换应用", systemImage: "square.grid.2x2")
        }
        .accessibilityIdentifier("shell.switch." + current.key)
        .popover(isPresented: $presented, attachmentAnchor: .rect(.bounds)) {
            destinations
                .padding(10)
                .presentationCompactAdaptation(.popover)
                .presentationBackground {
                    if opaque { Color(uiColor: .systemBackground) }
                    else { Rectangle().fill(.ultraThinMaterial) }
                }
                .onDisappear {
                    // Detach the current hosting controller only after its popover closes.
                    guard let target = pending else { return }
                    pending = nil
                    open(target)
                }
        }
    }

    @ViewBuilder private var destinations: some View {
        let modules = preferences.visibleModules
        if typeSize.isAccessibilitySize {
            ScrollView {
                VStack(spacing: 4) {
                    tile(nil)
                    ForEach(modules) { tile($0) }
                }
            }
            .frame(width: 240, height: 320)
        } else {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    tile(nil)
                    if let first = modules.first { tile(first) }
                }
                if modules.count > 1 {
                    GridRow {
                        ForEach(modules.dropFirst()) { tile($0) }
                    }
                }
            }
        }
    }

    private func tile(_ module: ModuleDescriptor?) -> some View {
        let target = module.map { ShellDestination.app($0.id) } ?? .home
        let selected = current == target
        let color = module?.color ?? Color.teal
        return Button {
            pending = selected ? nil : target
            presented = false
        } label: {
            VStack(spacing: 8) {
                Image(systemName: module?.icon ?? "house.fill")
                    .font(.title2).foregroundStyle(color)
                Text(module?.name ?? "首页")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
            }
            .padding(.vertical, 12)
            .frame(width: typeSize.isAccessibilitySize ? 230 : 112)
            .frame(minHeight: 94)
            .background(color.opacity(selected ? 0.17 : 0.06), in: RoundedRectangle(cornerRadius: 17))
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill").font(.caption)
                        .foregroundStyle(color).padding(7).accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("shell.open." + target.key)
    }
}

@MainActor struct MultiAppShell<Root: View>: View {
    @ObservedObject private var automatic: AutomaticCheckStore
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(ShellPreferences.storageKey) private var stored = Data()
    @SceneStorage("app.darkspace.shell.window.v1") private var windowSelection = ""
    @State private var phoneSelection = ""
    @State private var mounted = Set<ModuleID>()
    @State private var showingHome = false
    @State private var settingsChanged = false
    let root: (ModuleID, Bool, Bool, AnyView) -> Root

    init(automatic: AutomaticCheckStore,
         @ViewBuilder root: @escaping (ModuleID, Bool, Bool, AnyView) -> Root) {
        self.automatic = automatic
        self.root = root
    }

    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var preferences: ShellPreferences {
        ShellPreferences.restore(stored).forWindow(isPhone ? phoneSelection : windowSelection)
    }

    private func remember(_ id: ModuleID) {
        if isPhone { phoneSelection = id.rawValue }
        else { windowSelection = id.rawValue }
    }

    private func navigate(_ target: ShellDestination) {
        switch target {
        case .home:
            showingHome = true
        case .app(let id):
            // Recheck a possibly stale menu against the latest shared preferences.
            var latest = ShellPreferences.restore(stored)
            guard latest.enabled(id) else { settingsChanged = true; return }
            latest.select(id)
            guard let bytes = try? JSONEncoder().encode(latest) else { settingsChanged = true; return }
            stored = bytes
            remember(id)
            showingHome = false
        }
    }

    private func save(_ draft: ShellPreferences, from base: ShellPreferences) -> Bool {
        let latest = ShellPreferences.restore(stored)
        guard let shared = latest.applying(draft, from: base, opening: nil),
              let bytes = try? JSONEncoder().encode(shared) else { return false }
        let selected = shared.forWindow(preferences.last).current
        stored = bytes
        remember(selected)
        return true
    }

    var body: some View {
        let window = preferences
        let current = window.current
        ZStack {
            ForEach(ModuleDescriptor.installed) { module in
                let visible = !showingHome && current == module.id
                if visible || mounted.contains(module.id) {
                    let permitted = visible && automatic.value.permits(
                        module.id, in: window, active: scenePhase == .active)
                    let interactive = visible && automatic.value.permitsBrowserSession(
                        module.id, in: window, background: scenePhase == .background)
                    let switcher = ShellSwitcher(current: .app(module.id), preferences: window) { target in
                        guard !showingHome, preferences.current == module.id else { return }
                        navigate(target)
                    }
                    let content = root(module.id, permitted, interactive, AnyView(switcher))
                        .environment(\.scenePhase, visible || scenePhase == .background ? scenePhase : .inactive)
                        .disabled(!visible)
                    ModuleSurface(content: content, visible: visible)
                        .ignoresSafeArea(.container)
                        .allowsHitTesting(visible)
                        .accessibilityHidden(!visible)
                        .zIndex(visible ? 1 : 0)
                }
            }
            if showingHome {
                OneLogHome(preferences: window, automatic: automatic, open: navigate, save: save)
                    .zIndex(2)
            }
        }
        .onChange(of: stored) { _, _ in BookWakeBridge.shared.refresh() }
        .onChange(of: current, initial: true) { _, next in
            if !showingHome { mounted.insert(next) }
            if !isPhone { windowSelection = next.rawValue }
        }
        .onChange(of: showingHome) { _, home in
            if !home { mounted.insert(preferences.current) }
        }
        .alert("应用设置已更新", isPresented: $settingsChanged) {
            Button("知道了", role: .cancel) {}
        } message: { Text("该应用可能已被另一窗口隐藏。请在首页查看可用应用。") }
    }
}

@MainActor private struct OneLogHome: View {
    let preferences: ShellPreferences
    @ObservedObject var automatic: AutomaticCheckStore
    let open: (ShellDestination) -> Void
    let save: (ShellPreferences, ShellPreferences) -> Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            List {
                Section("我的应用") {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        ForEach(preferences.visibleModules) { module in
                            Button { open(.app(module.id)) } label: {
                                VStack(spacing: 10) {
                                    Image(systemName: module.icon).font(.title2)
                                        .foregroundStyle(module.color)
                                        .frame(width: 52, height: 52)
                                        .background(module.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
                                    Text(module.name).font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary).minimumScaleFactor(0.75)
                                }
                                .padding(.vertical, 8).frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("shell.home." + module.id.rawValue)
                        }
                    }
                }
                Section("统一管理") {
                    NavigationLink {
                        GlobalSettings()
                    } label: {
                        Label("全局设置", systemImage: "gearshape")
                    }.accessibilityIdentifier("shell.settings")
                    NavigationLink {
                        AppManagement(initial: preferences, save: save)
                    } label: {
                        Label("管理应用", systemImage: "slider.horizontal.3")
                    }.accessibilityIdentifier("shell.manage")
                    NavigationLink {
                        BackupCenter(modules: preferences.orderedModules, preferences: preferences) { id in
                            open(.app(id))
                        }
                    } label: {
                        Label("备份与恢复", systemImage: "externaldrive")
                    }.accessibilityIdentifier("shell.backup")
                    NavigationLink {
                        CloudSettings(manager: .shared)
                    } label: {
                        Label("加密云同步", systemImage: "icloud.and.arrow.up")
                    }.accessibilityIdentifier("shell.cloud")
                    NavigationLink {
                        AutomaticCheckControls(store: automatic, modules: preferences.orderedModules)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("自动检查")
                                Text(automatic.value.summary).font(.subheadline).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "arrow.triangle.2.circlepath") }
                    }.accessibilityIdentifier("shell.checks")
                }
            }
            .navigationTitle("OneLog").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ShellSwitcher(current: .home, preferences: preferences, open: open)
                }
            }
        }
    }
}

private struct GlobalSettings: View {
    @AppStorage(ScenePrivacy.preference) private var conceal = true

    var body: some View {
        Form {
            Section {
                Toggle("切到后台时遮盖内容", isOn: $conceal)
                    .accessibilityIdentifier("shell.settings.privacy")
            } header: {
                Text("隐私")
            } footer: {
                Text("适用于所有应用和窗口。关闭后，系统多任务预览可能显示当前页面。")
            }
        }
        .navigationTitle("全局设置").navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor private struct AppManagement: View {
    @State private var original: ShellPreferences
    @State private var draft: ShellPreferences
    @State private var showingDiscard = false
    @State private var conflict = false
    @Environment(\.dismiss) private var dismiss
    let save: (ShellPreferences, ShellPreferences) -> Bool

    init(initial: ShellPreferences, save: @escaping (ShellPreferences, ShellPreferences) -> Bool) {
        _original = State(initialValue: initial)
        _draft = State(initialValue: initial)
        self.save = save
    }

    private var ordered: [ModuleDescriptor] { draft.orderedModules }

    var body: some View {
        List {
            Section {
                Picker("新窗口打开", selection: Binding(
                    get: { draft.startup },
                    set: { draft.setStartup($0) }
                )) {
                    Text("上次使用的应用").tag(nil as ModuleID?)
                    ForEach(ordered.filter { draft.enabled($0.id) }) { module in
                        Label(module.name, systemImage: module.icon).tag(Optional(module.id))
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("shell.startup")
            } footer: {
                Text("恢复已有窗口时，优先回到该窗口上次打开的应用。")
            }
            Section {
                ForEach(ordered) { module in
                    Toggle(isOn: Binding(get: { draft.enabled(module.id) }, set: {
                        draft.setEnabled($0, for: module.id)
                    })) {
                        Label(module.name, systemImage: module.icon)
                    }
                    .disabled(draft.enabled(module.id) && draft.order.count - draft.disabled.count == 1)
                    .accessibilityIdentifier("shell.enable." + module.id.rawValue)
                    .accessibilityActions {
                        if draft.order.first != module.id.rawValue {
                            Button("上移") { draft.step(module.id, up: true) }
                        }
                        if draft.order.last != module.id.rawValue {
                            Button("下移") { draft.step(module.id, up: false) }
                        }
                    }
                }.onMove { offsets, destination in
                    var ids = draft.order
                    ids.move(fromOffsets: offsets, toOffset: destination)
                    draft.reorder(ids)
                }
            } header: {
                Text("显示与排序")
            } footer: {
                Text("至少保留一个应用。停用会隐藏入口，所有记录仍保存在本机。")
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("管理应用").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(draft != original)
        .toolbar {
            if draft != original {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { showingDiscard = true }
                        .accessibilityIdentifier("shell.cancel")
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") {
                    if save(draft, original) { dismiss() }
                    else { conflict = true }
                }.accessibilityIdentifier("shell.apply")
            }
        }
        .confirmationDialog("放弃未保存的应用设置？", isPresented: $showingDiscard, titleVisibility: .visible) {
            Button("放弃更改", role: .destructive) { dismiss() }.accessibilityIdentifier("shell.discard")
            Button("继续编辑", role: .cancel) {}
        }
        .alert("另一窗口已更新应用设置", isPresented: $conflict) {
            Button("返回首页") { dismiss() }
        } message: { Text("本次更改未保存，请重新打开管理应用。") }
    }
}

#if DEBUG
struct ShellPreview: PreviewProvider {
    static var previews: some View {
        let storage = UserDefaults(suiteName: "app.darkspace.shell.preview")!
        return MultiAppShell(automatic: AutomaticCheckStore(defaults: storage)) { id, _, _, switcher in
            NavigationStack {
                Text(id.rawValue).toolbar {
                    ToolbarItem(placement: .topBarLeading) { switcher }
                }
            }
        }.defaultAppStorage(storage)
    }
}
#endif
