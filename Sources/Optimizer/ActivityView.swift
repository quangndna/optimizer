import AppKit
import SwiftUI

/// Every running app (helpers rolled up under their app), with live CPU and
/// memory, search, sorting, and quit / force quit / uninstall actions.
struct ActivityView: View {
    enum SortKey: String, CaseIterable { case memory = "Memory", cpu = "CPU", name = "Name" }

    @ObservedObject var state: AppState
    @ObservedObject private var monitor: Monitor
    @ObservedObject private var themeStore: ThemeStore
    @State private var search = ""
    @State private var sort: SortKey = .memory
    @State private var showBackground = false
    @State private var pendingQuit: ProcGroup?

    init(state: AppState) {
        self.state = state
        monitor = state.monitor
        themeStore = state.themeStore
    }

    private var theme: Theme { themeStore.theme }

    private var rows: [ProcGroup] {
        let q = search.trimmingCharacters(in: .whitespaces)
        let ownPid = ProcessInfo.processInfo.processIdentifier
        var list = monitor.processes.filter { !$0.pids.contains(ownPid) && (showBackground || $0.isApp) }
        if !q.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(q) } }
        switch sort {
        case .memory: return list   // already heaviest-first
        case .cpu: return list.sorted { $0.cpuPercent > $1.cpuPercent }
        case .name: return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    var body: some View {
        let list = rows
        let totalMem = monitor.processes.reduce(UInt64(0)) { $0 + $1.memoryBytes }
        let appCount = monitor.processes.filter(\.isApp).count
        let maxCPU = max(100, list.map(\.cpuPercent).max() ?? 100)

        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(title: "Running Apps",
                           subtitle: "\(appCount) apps · \(monitor.processes.count - appCount) background processes · \(Fmt.bytes(totalMem)) in use · CPU \(Int(monitor.system.cpuPercent.rounded()))%")

                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                        TextField("Search running apps", text: $search)
                            .textFieldStyle(.plain).font(.system(size: 12))
                    }
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(0.06)))
                    .frame(maxWidth: 280)

                    Picker("", selection: $showBackground) {
                        Text("Apps").tag(false)
                        Text("All Processes").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 190)

                    Spacer()
                    Text("Sort by").font(.system(size: 11)).foregroundStyle(.secondary)
                    Picker("", selection: $sort) {
                        ForEach(SortKey.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 210)
                }

                // Column header
                HStack(spacing: 12) {
                    Text("APP").frame(maxWidth: .infinity, alignment: .leading)
                    Text("CPU").frame(width: 150, alignment: .leading)
                    Text("MEMORY").frame(width: 170, alignment: .leading)
                    Color.clear.frame(width: 64, height: 1)
                }
                .font(.system(size: 9.5, weight: .semibold))
                .kerning(0.6)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 12)
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 6)

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(list) { p in
                        ActivityRow(
                            proc: p, maxCPU: maxCPU, ramTotal: monitor.system.ramTotalBytes, theme: theme,
                            canUninstall: canUninstall(p),
                            onQuit: { force in quit(p, force: force) },
                            onReveal: { if let path = p.iconPath { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) } },
                            onUninstall: { if let path = p.iconPath { state.openUninstaller(forBundleAt: path) } })
                    }
                    if list.isEmpty {
                        Text(monitor.processes.isEmpty ? "Reading processes…" : "No matches.")
                            .font(.system(size: 12)).foregroundStyle(.tertiary).padding(.vertical, 24)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }

            Divider()
            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                Text("Quit asks the app to close normally. Force Quit (⌥-click, or right-click) ends it at once and unsaved work is lost.")
            }
            .font(.system(size: 10.5)).foregroundStyle(.secondary)
            .padding(.horizontal, 24).padding(.vertical, 10)
        }
    }

    private func canUninstall(_ p: ProcGroup) -> Bool {
        guard let path = p.iconPath, path.hasSuffix(".app"),
              let app = AppUninstaller.makeApp(URL(fileURLWithPath: path)) else { return false }
        return !AppUninstaller.isProtected(app) && !path.hasPrefix("/System/")
    }

    private func quit(_ p: ProcGroup, force: Bool) {
        if force {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Force quit \(p.name)?"
            alert.informativeText = "It will close immediately. Any unsaved work in it will be lost."
            alert.addButton(withTitle: "Force Quit")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        monitor.kill(p, force: force)
    }
}

private struct ActivityRow: View {
    let proc: ProcGroup
    let maxCPU: Double
    let ramTotal: UInt64
    let theme: Theme
    let canUninstall: Bool
    var onQuit: (_ force: Bool) -> Void
    var onReveal: () -> Void
    var onUninstall: () -> Void
    @State private var hovering = false

    private var memPct: Double { ramTotal == 0 ? 0 : Double(proc.memoryBytes) / Double(ramTotal) * 100 }

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: IconLoader.icon(for: proc.iconPath))
                    .resizable().frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(proc.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Text(proc.pids.count == 1 ? "1 process" : "\(proc.pids.count) processes")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Meter(value: String(format: "%.1f%%", proc.cpuPercent),
                  fraction: proc.cpuPercent / maxCPU,
                  color: theme.level(proc.cpuPercent, warnAt: 50, dangerAt: 90))
                .frame(width: 150)

            Meter(value: Fmt.bytes(proc.memoryBytes),
                  fraction: memPct / 100 * 4,   // 25% of RAM fills the bar
                  color: theme.level(memPct, warnAt: 20, dangerAt: 40))
                .frame(width: 170)

            HStack(spacing: 4) {
                Button { onQuit(NSApp.currentEvent?.modifierFlags.contains(.option) ?? false) } label: {
                    Text("Quit").font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered).controlSize(.small)
                .help("Quit \(proc.name) — ⌥-click to force quit")
            }
            .frame(width: 64, alignment: .trailing)
            .opacity(hovering ? 1 : 0)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(hovering ? Color.primary.opacity(0.06) : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Quit \(proc.name)") { onQuit(false) }
            Button("Force Quit \(proc.name)…") { onQuit(true) }
            Divider()
            Button("Reveal in Finder", action: onReveal).disabled(proc.iconPath == nil)
            if canUninstall {
                Button("Uninstall \(proc.name)…", action: onUninstall)
            }
        }
    }
}

private struct Meter: View {
    let value: String
    let fraction: Double
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit()
                .frame(width: 62, alignment: .trailing)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.07))
                    Capsule().fill(color.opacity(0.85))
                        .frame(width: max(2, geo.size.width * min(1, max(0, fraction))))
                }
            }
            .frame(height: 5)
        }
    }
}
