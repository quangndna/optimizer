import AppKit
import SwiftUI

// MARK: - Navigation

/// The main window's sections, grouped in the sidebar.
enum AppSection: String, CaseIterable, Identifiable {
    case overview, activity, storage, uninstall

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .activity: return "Running Apps"
        case .storage: return "Clean Up"
        case .uninstall: return "Uninstall Apps"
        }
    }

    var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.50percent"
        case .activity: return "square.stack.3d.up"
        case .storage: return "sparkles"
        case .uninstall: return "xmark.bin"
        }
    }

    static let monitorGroup: [AppSection] = [.overview, .activity]
    static let maintenanceGroup: [AppSection] = [.storage, .uninstall]
}

/// Shared state of the main window: which section is showing, plus the models
/// behind each section (kept alive while the app runs, so switching sections
/// never loses a scan in progress).
@MainActor
final class AppState: ObservableObject {
    @Published var section: AppSection = .overview
    let monitor: Monitor
    let themeStore: ThemeStore
    let storage = StorageModel()
    let uninstall = UninstallModel()

    init(monitor: Monitor, themeStore: ThemeStore) {
        self.monitor = monitor
        self.themeStore = themeStore
    }

    func go(_ section: AppSection) {
        self.section = section
        prepare(section)
    }

    /// Starts whatever work a section needs the first time it's shown.
    func prepare(_ section: AppSection) {
        switch section {
        case .overview, .activity:
            monitor.refreshProcesses()
        case .storage:
            storage.startIfNeeded()
        case .uninstall:
            if uninstall.apps.isEmpty && !uninstall.loadingApps { uninstall.loadApps() }
        }
    }

    /// Jumps to the uninstaller with a running app pre-selected.
    func openUninstaller(forBundleAt path: String) {
        guard let app = AppUninstaller.makeApp(URL(fileURLWithPath: path)),
              !AppUninstaller.isProtected(app) else { return }
        go(.uninstall)
        uninstall.select(app)
    }
}

// MARK: - Window

/// One window for everything: monitoring, cleanup and uninstalling. While it's
/// open the app shows in the Dock and the app switcher like a normal app; when
/// it closes the app goes back to living only in the menu bar.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    let state: AppState
    private var window: NSWindow?

    init(state: AppState) {
        self.state = state
    }

    func show(_ section: AppSection? = nil) {
        NSApp.setActivationPolicy(.regular)
        state.monitor.windowVisible = true

        if window == nil {
            let host = NSHostingView(rootView: MainView(state: state))
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1040, height: 680),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            win.title = "Optimizer"
            win.titlebarAppearsTransparent = true
            win.titleVisibility = .hidden   // each page shows its own large title
            win.isOpaque = false            // frosted glass, like the menu bar panel
            win.backgroundColor = .clear
            win.isMovableByWindowBackground = true
            win.contentView = host
            win.contentMinSize = NSSize(width: 900, height: 580)
            win.isReleasedWhenClosed = false
            win.setFrameAutosaveName("OptimizerMainWindow")
            if !win.setFrameUsingName("OptimizerMainWindow") { win.center() }
            win.delegate = self
            window = win
        }

        state.go(section ?? state.section)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        state.monitor.windowVisible = false
        NSApp.setActivationPolicy(.accessory)
    }
}

// MARK: - Root view

struct MainView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var monitor: Monitor
    @ObservedObject private var themeStore: ThemeStore
    @ObservedObject private var uninstall: UninstallModel
    @ObservedObject private var storage: StorageModel

    init(state: AppState) {
        self.state = state
        monitor = state.monitor
        themeStore = state.themeStore
        uninstall = state.uninstall
        storage = state.storage
    }

    private var theme: Theme { themeStore.theme }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 220)
            Rectangle().fill(.primary.opacity(0.08)).frame(width: 0.5)
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { ThemeBackground(theme: theme).ignoresSafeArea() }
        .ignoresSafeArea(edges: .top)
        .frame(minWidth: 900, minHeight: 580)
        .environment(\.colorScheme, theme.scheme)
        .tint(theme.accent)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Brand, below the window's traffic lights.
            HStack(spacing: 7) {
                Image(systemName: "gauge.with.dots.needle.bottom.50percent")
                    .font(.system(size: 14, weight: .semibold))
                Text("Optimizer")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.top, 52)
            .padding(.bottom, 18)

            SidebarGroupLabel("MONITOR")
            ForEach(AppSection.monitorGroup) { row($0) }
            SidebarGroupLabel("MAINTENANCE").padding(.top, 14)
            ForEach(AppSection.maintenanceGroup) { row($0) }

            Spacer()
            sidebarFooter
        }
        .background(Color.primary.opacity(0.025))
    }

    private func row(_ s: AppSection) -> some View {
        SidebarRow(section: s, badge: badge(for: s), selected: state.section == s,
                   accent: theme.accent) { state.go(s) }
            .padding(.horizontal, 10)
    }

    private func badge(for s: AppSection) -> String? {
        switch s {
        case .overview:
            return "\(Int(monitor.system.cpuPercent.rounded()))%"
        case .activity:
            let apps = monitor.processes.filter(\.isApp).count
            return apps == 0 ? nil : "\(apps)"
        case .storage:
            let free = monitor.system.diskTotalBytes &- monitor.system.diskUsedBytes
            return monitor.system.diskTotalBytes == 0 ? nil : Fmt.compact(free) + " free"
        case .uninstall:
            return uninstall.apps.isEmpty ? nil : "\(uninstall.apps.count)"
        }
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(.primary.opacity(0.08)).frame(height: 0.5)
            HStack(spacing: 4) {
                SidebarRing(label: "CPU", percent: monitor.system.cpuPercent,
                            detail: "\(ProcessInfo.processInfo.activeProcessorCount) cores",
                            fill: theme.ringFill(monitor.system.cpuPercent))
                SidebarRing(label: "RAM", percent: monitor.system.ramPercent,
                            detail: Fmt.bytes(monitor.system.ramUsedBytes),
                            fill: theme.ringFill(monitor.system.ramPercent))
                SidebarRing(label: "SSD", percent: monitor.system.diskPercent,
                            detail: Fmt.compact(monitor.system.diskTotalBytes &- monitor.system.diskUsedBytes) + " free",
                            fill: theme.ringFill(monitor.system.diskPercent, warnAt: 85, dangerAt: 95))
            }
            .padding(.vertical, 4)
            HStack(spacing: 8) {
                Text("Theme").font(.system(size: 10)).foregroundStyle(.secondary)
                ForEach(Theme.all) { t in
                    Button { themeStore.select(t.id) } label: {
                        Circle()
                            .fill(t.scheme == .light ? Color.white : Color.black)
                            .overlay(Circle().strokeBorder(t.accent, lineWidth: 2.5))
                            .overlay(Circle().strokeBorder(.primary.opacity(t.id == theme.id ? 0.8 : 0), lineWidth: 1.5).padding(-3))
                            .frame(width: 13, height: 13)
                    }
                    .buttonStyle(.plain)
                    .help(t.name)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        switch state.section {
        case .overview:
            OverviewView(state: state)
        case .activity:
            ActivityView(state: state)
        case .storage:
            StorageView(model: storage, themeStore: themeStore, embedded: true,
                        onOpenUninstaller: { state.go(.uninstall) })
        case .uninstall:
            UninstallView(model: uninstall, themeStore: themeStore, embedded: true)
        }
    }
}

private struct SidebarGroupLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .kerning(0.6)
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 20)
            .padding(.bottom, 5)
    }
}

private struct SidebarRow: View {
    let section: AppSection
    let badge: String?
    let selected: Bool
    let accent: Color
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: section.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? accent : .secondary)
                    .frame(width: 20)
                Text(section.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                Spacer(minLength: 4)
                if let badge {
                    Text(badge)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.primary.opacity(0.10)
                          : hovering ? Color.primary.opacity(0.05) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A small animated ring gauge for the sidebar footer.
private struct SidebarRing: View {
    let label: String
    let percent: Double
    let detail: String
    let fill: AnyShapeStyle

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.08), lineWidth: 4.5)
                Circle()
                    .trim(from: 0, to: min(1, max(0, percent / 100)))
                    .stroke(fill, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int(percent.rounded()))")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: percent))
            }
            .frame(width: 44, height: 44)
            .animation(.easeOut(duration: 0.6), value: Int(percent.rounded()))

            Text(label)
                .font(.system(size: 10, weight: .semibold))
            Text(detail)
                .font(.system(size: 9, design: .rounded))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }
}

extension Theme {
    /// A single colour for a load level: accent when healthy, then warn, then danger.
    func level(_ pct: Double, warnAt: Double = 68, dangerAt: Double = 85) -> Color {
        pct >= dangerAt ? danger : pct >= warnAt ? warn : accent
    }
}
