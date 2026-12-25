import SwiftUI
import AppKit

/// The dropdown panel. Three ring gauges (CPU / RAM / SSD) over a list of the
/// memory-hungriest apps, each with its real icon and a one-click quit.
/// Designed to feel native and quiet — color only appears when something needs
/// attention.
struct PanelView: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var themeStore: ThemeStore
    var onQuit: () -> Void
    var onOpenStorage: () -> Void = {}
    var onOpenMain: () -> Void = {}
    /// When given, the panel shows Storage and Uninstall tabs next to Activity.
    var state: AppState? = nil
    var onOpenSection: (AppSection) -> Void = { _ in }
    @AppStorage("panelTab") var tab: PanelTab = .activity
    private var theme: Theme { themeStore.theme }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if state != nil { tabBar }
            Group {
                switch state == nil ? .activity : tab {
                case .activity:
                    VStack(alignment: .leading, spacing: 0) {
                        rings
                        Divider().overlay(.primary.opacity(0.08)).padding(.horizontal, 16)
                        processSection
                        Spacer(minLength: 0)
                    }
                case .storage:
                    if let state {
                        PanelStorageTab(storage: state.storage, monitor: monitor, theme: theme,
                                        onOpenFull: { onOpenSection(.storage) })
                    }
                case .uninstall:
                    if let state {
                        PanelUninstallTab(model: state.uninstall, theme: theme,
                                          onOpenFull: { onOpenSection(.uninstall) })
                    }
                }
            }
            .frame(height: state == nil ? nil : 340, alignment: .top)
            footer
        }
        .frame(width: 340)
        .background(ThemeBackground(theme: theme))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.primary.opacity(0.12), lineWidth: 0.5)
        )
        .environment(\.colorScheme, theme.scheme)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: "gauge.with.dots.needle.bottom.50percent")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
            Text("Optimizer")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
            Spacer()
            Text(MachineInfo.summary)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, state == nil ? 14 : 10)
    }

    // MARK: Tabs

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(PanelTab.allCases) { t in
                Button { tab = t } label: {
                    Label(t.title, systemImage: t.icon)
                        .font(.system(size: 11, weight: tab == t ? .semibold : .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(tab == t ? Color.primary.opacity(0.12) : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(tab == t ? .primary : .secondary)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.primary.opacity(0.05)))
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    // MARK: Gauges

    private var rings: some View {
        HStack(spacing: 0) {
            RingGauge(label: "CPU", percent: monitor.system.cpuPercent,
                      detail: "\(ProcessInfo.processInfo.activeProcessorCount) cores",
                      fill: theme.ringFill(monitor.system.cpuPercent))
            RingGauge(label: "Memory", percent: monitor.system.ramPercent,
                      detail: Fmt.bytes(monitor.system.ramUsedBytes),
                      fill: theme.ringFill(monitor.system.ramPercent))
            RingGauge(label: "Disk", percent: monitor.system.diskPercent,
                      detail: Fmt.compact(monitor.system.diskTotalBytes - monitor.system.diskUsedBytes) + " free",
                      fill: theme.ringFill(monitor.system.diskPercent, warnAt: 85, dangerAt: 95),
                      onTap: { if state != nil { tab = .storage } else { onOpenStorage() } })
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 14)
    }

    // MARK: Processes

    private var processSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("TOP APPS BY MEMORY")
                .font(.system(size: 9.5, weight: .semibold))
                .kerning(0.6)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 16)
                .padding(.top, 13)
                .padding(.bottom, 6)

            if monitor.processes.isEmpty {
                Text("Reading processes…")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 14)
            } else {
                VStack(spacing: 1) {
                    ForEach(monitor.topProcesses.prefix(state == nil ? 8 : 6)) { proc in
                        ProcessRow(proc: proc) { force in
                            monitor.kill(proc, force: force)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 7) {
            ForEach(Theme.all) { t in
                ThemeSwatch(theme: t, selected: t.id == theme.id) {
                    themeStore.select(t.id)
                }
            }
            Spacer()
            Button(action: onOpenMain) {
                Label("Open Optimizer", systemImage: "macwindow")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.accent)
            .help("Overview, running apps, clean up and uninstall — all in one window")
            .padding(.trailing, 6)
            Button(action: onQuit) {
                Image(systemName: "power")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Quit Optimizer")
        }
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.primary.opacity(0.04))
    }
}

// MARK: - Ring gauge

private struct RingGauge: View {
    let label: String
    let percent: Double
    let detail: String
    let fill: AnyShapeStyle
    var onTap: (() -> Void)? = nil
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 7) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.07), lineWidth: 5.5)
                Circle()
                    .trim(from: 0, to: min(1, max(0, percent / 100)))
                    .stroke(
                        fill,
                        style: StrokeStyle(lineWidth: 5.5, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.45), value: percent)
                Text("\(Int(percent.rounded()))")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .frame(width: 60, height: 60)

            HStack(spacing: 3) {
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                if onTap != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .opacity(hovering ? 1 : 0.45)
                }
            }
            Text(detail)
                .font(.system(size: 9.5, design: .rounded))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hovering && onTap != nil ? Color.primary.opacity(0.05) : .clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { onTap?() }
        .help(onTap != nil ? "Open Storage — see what's filling your disk" : "")
    }
}

// MARK: - Theme swatch

private struct ThemeSwatch: View {
    let theme: Theme
    let selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                // Background tone (black vs white) + accent ring — conveys the
                // whole theme, so a dark-blue and a light-blue theme stay distinct.
                Circle().fill(theme.scheme == .light ? Color.white : Color.black)
                Circle().strokeBorder(theme.ringFill(45), lineWidth: 2.5)
            }
            .frame(width: 14, height: 14)
            .overlay(Circle().strokeBorder(.primary.opacity(0.22), lineWidth: 0.5))
            .overlay(
                Circle().strokeBorder(.primary.opacity(selected ? 0.85 : 0), lineWidth: 1.5)
                    .padding(-3)
            )
        }
        .buttonStyle(.plain)
        .help(theme.name)
    }
}

// MARK: - Process row

private struct ProcessRow: View {
    let proc: ProcGroup
    var onKill: (_ force: Bool) -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            Image(nsImage: IconLoader.icon(for: proc.iconPath))
                .resizable()
                .frame(width: 18, height: 18)

            Text(proc.name)
                .font(.system(size: 12.5))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 4)

            if proc.cpuPercent >= 1 {
                Text(String(format: "%.0f%%", proc.cpuPercent))
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }

            Text(Fmt.bytes(proc.memoryBytes))
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 56, alignment: .trailing)

            Button {
                let force = NSApp.currentEvent?.modifierFlags.contains(.option) ?? false
                onKill(force)
            } label: {
                Image(systemName: "eject.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(hovering ? Color.white : .clear)
                    .frame(width: 18, height: 18)
                    .background(
                        Circle().fill(hovering ? Color.red : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .help("Quit \(proc.name) — ⌥-click to force quit")
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovering ? Color.primary.opacity(0.06) : .clear)
        )
        .onHover { hovering = $0 }
    }
}

// MARK: - Helpers

/// Tasteful, quiet color ramp: neutral until it matters, then orange, then red.
enum Palette {
    static func tint(_ pct: Double, red: Double = 88, orange: Double = 70) -> Color {
        if pct >= red { return .red }
        if pct >= orange { return .orange }
        return .accentColor
    }
}

/// System icon for an app/executable path, cached so refreshes stay cheap.
enum IconLoader {
    private static let cache = NSCache<NSString, NSImage>()
    private static let fallback: NSImage = {
        NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
            ?? NSImage(size: NSSize(width: 18, height: 18))
    }()

    static func icon(for path: String?) -> NSImage {
        guard let path, !path.isEmpty else { return fallback }
        if let cached = cache.object(forKey: path as NSString) { return cached }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 18, height: 18)
        cache.setObject(img, forKey: path as NSString)
        return img
    }
}

/// Machine summary like "M3 Pro · 36 GB" for the header.
enum MachineInfo {
    static let summary: String = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var brand = [CChar](repeating: 0, count: size)
        sysctlbyname("machdep.cpu.brand_string", &brand, &size, nil, 0)
        let cpu = String(cString: brand).replacingOccurrences(of: "Apple ", with: "")
        let ramGB = Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded())
        return cpu.isEmpty ? "\(ramGB) GB" : "\(cpu) · \(ramGB) GB"
    }()
}

// MARK: - Panel tabs

enum PanelTab: String, CaseIterable, Identifiable {
    case activity, storage, uninstall
    var id: String { rawValue }
    var title: String {
        switch self {
        case .activity: return "Activity"
        case .storage: return "Storage"
        case .uninstall: return "Uninstall"
        }
    }
    var icon: String {
        switch self {
        case .activity: return "gauge.with.dots.needle.50percent"
        case .storage: return "internaldrive"
        case .uninstall: return "xmark.bin"
        }
    }
}

/// Disk usage plus the known junk targets, each cleanable in one click.
private struct PanelStorageTab: View {
    @ObservedObject var storage: StorageModel
    @ObservedObject var monitor: Monitor
    let theme: Theme
    var onOpenFull: () -> Void

    var body: some View {
        let sys = monitor.system
        let free = sys.diskTotalBytes &- sys.diskUsedBytes
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Fmt.compact(free)) free")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                    Spacer()
                    Text("\(Fmt.compact(sys.diskUsedBytes)) of \(Fmt.compact(sys.diskTotalBytes)) used")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                .monospacedDigit()
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.primary.opacity(0.08))
                        Capsule().fill(theme.level(sys.diskPercent, warnAt: 85, dangerAt: 95))
                            .frame(width: max(4, geo.size.width * min(1, sys.diskPercent / 100)))
                    }
                }
                .frame(height: 7)
            }
            .padding(.horizontal, 16)

            HStack {
                Text("CLEANABLE").font(.system(size: 9.5, weight: .semibold)).kerning(0.6).foregroundStyle(.tertiary)
                Spacer()
                if storage.reclaimableTotal > 0 {
                    Text("\(Fmt.compact(UInt64(storage.reclaimableTotal))) can be freed")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.green)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)

            if storage.quickScanning || storage.phase == .scanning {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Looking for caches and junk…").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 30)
            } else if storage.reclaimables.isEmpty {
                VStack(spacing: 8) {
                    Text("Find caches, logs and build junk you can safely remove.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button { storage.quickScan() } label: {
                        Label("Scan for junk", systemImage: "sparkles").font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                }
                .frame(maxWidth: .infinity).padding(.horizontal, 20).padding(.vertical, 22)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(storage.reclaimables) { item in
                            PanelReclaimRow(item: item, cleaning: storage.cleaning.contains(item.id)) {
                                storage.clean(item)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                }
            }

            Spacer(minLength: 0)
            HStack {
                if !storage.reclaimables.isEmpty && !storage.quickScanning {
                    Button { storage.quickScan() } label: {
                        Label("Rescan", systemImage: "arrow.clockwise").font(.system(size: 10.5, weight: .medium))
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: onOpenFull) {
                    Text("Largest folders →").font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(.plain).foregroundStyle(theme.accent)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .onAppear {
            if storage.reclaimables.isEmpty && !storage.quickScanning && storage.phase != .scanning {
                storage.quickScan()
            }
        }
    }
}

private struct PanelReclaimRow: View {
    let item: Reclaimable
    let cleaning: Bool
    var onAction: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: item.action == .reveal ? "folder" : item.action == .emptyTrash ? "trash"
                  : item.action == .deleteSnapshots ? "clock.badge.xmark" : "sparkles")
                .font(.system(size: 11.5))
                .foregroundStyle(item.action == .reveal ? AnyShapeStyle(.secondary) : AnyShapeStyle(.green))
                .frame(width: 18)
            Text(item.title).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                .help(item.note)
            Spacer(minLength: 4)
            if item.size > 0 {
                Text(Fmt.bytes(UInt64(item.size)))
                    .font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            Group {
                if cleaning {
                    ProgressView().controlSize(.mini)
                } else {
                    Button(action: onAction) {
                        Text(item.action == .reveal ? "Show" : item.action == .emptyTrash ? "Empty" : "Clean")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(item.action == .reveal ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
                }
            }
            .frame(width: 40, alignment: .trailing)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(hovering ? Color.primary.opacity(0.06) : .clear))
        .onHover { hovering = $0 }
    }
}

/// Search an app, tap it to see its leftovers, uninstall in place.
private struct PanelUninstallTab: View {
    @ObservedObject var model: UninstallModel
    let theme: Theme
    var onOpenFull: () -> Void
    @State private var query = ""

    private var list: [InstalledApp] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let base = q.isEmpty ? model.apps : model.apps.filter { $0.name.localizedCaseInsensitiveContains(q) }
        return base.sorted { $0.size > $1.size }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 10.5)).foregroundStyle(.secondary)
                TextField("Search apps to uninstall", text: $query)
                    .textFieldStyle(.plain).font(.system(size: 12))
                if model.loadingApps { ProgressView().controlSize(.mini) }
            }
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(0.07)))
            .padding(.horizontal, 14)

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(list) { app in
                        if model.selected?.id == app.id {
                            expanded(app)
                        } else {
                            PanelAppRow(app: app) { model.select(app) }
                        }
                    }
                    if !model.loadingApps && list.isEmpty {
                        Text(query.isEmpty ? "No removable apps found." : "No matches.")
                            .font(.system(size: 11.5)).foregroundStyle(.tertiary).padding(.vertical, 20)
                    }
                }
                .padding(.horizontal, 8)
            }

            HStack {
                Text("Largest first · moved to Trash, can be restored")
                    .font(.system(size: 10)).foregroundStyle(.tertiary)
                Spacer()
                Button(action: onOpenFull) {
                    Text("Details →").font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(.plain).foregroundStyle(theme.accent)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .onAppear {
            if model.apps.isEmpty && !model.loadingApps { model.loadApps() }
        }
    }

    /// The selected app: what goes, and the Uninstall button.
    private func expanded(_ app: InstalledApp) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(nsImage: IconLoader.icon(for: app.url.path)).resizable().frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    if model.scanningLeftovers {
                        Text("Finding leftovers…").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    } else {
                        let leftovers = model.items.filter { !$0.isBundle }.count
                        Text(leftovers == 0 ? "No leftovers found"
                             : "+ \(leftovers) leftover\(leftovers == 1 ? "" : "s") · \(Fmt.bytes(UInt64(max(0, model.leftoverSize))))")
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { model.selected = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
            }

            if let outcome = model.outcome {
                Text(outcome.trashedCount > 0
                     ? "Moved \(outcome.trashedCount) item\(outcome.trashedCount == 1 ? "" : "s") to the Trash"
                     : outcome.quitFailed ? "\(outcome.appName) didn’t quit — nothing removed" : "Nothing was removed")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(outcome.trashedCount > 0 ? .green : .orange)
                if !outcome.failed.isEmpty {
                    Button("Some items need your password — open in Finder") {
                        if let f = outcome.failed.first { NSWorkspace.shared.activateFileViewerSelecting([f.url]) }
                    }
                    .buttonStyle(.link).font(.system(size: 10.5))
                }
            }

            HStack(spacing: 8) {
                Button(action: onOpenFull) {
                    Text("Review items").font(.system(size: 11, weight: .medium)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.small)
                Button { model.uninstall() } label: {
                    Text(model.removing ? "Removing…" : "Uninstall · \(Fmt.bytes(UInt64(max(0, model.checkedSize))))")
                        .font(.system(size: 11, weight: .semibold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.red).controlSize(.small)
                .disabled(model.scanningLeftovers || model.removing || model.checked.isEmpty)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.07)))
    }
}

private struct PanelAppRow: View {
    let app: InstalledApp
    var onSelect: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            Image(nsImage: IconLoader.icon(for: app.url.path)).resizable().frame(width: 18, height: 18)
            Text(app.name).font(.system(size: 12)).lineLimit(1)
            Spacer(minLength: 4)
            if app.size > 0 {
                Text(Fmt.bytes(UInt64(app.size)))
                    .font(.system(size: 11, weight: .medium, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                .foregroundStyle(.tertiary).opacity(hovering ? 1 : 0)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(hovering ? Color.primary.opacity(0.06) : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onSelect)
    }
}
