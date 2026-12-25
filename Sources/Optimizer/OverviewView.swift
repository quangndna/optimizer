import Charts
import SwiftUI

/// The landing page: the machine's health at a glance, the heaviest apps, and
/// one-click paths into cleanup and uninstalling.
struct OverviewView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var monitor: Monitor
    @ObservedObject private var themeStore: ThemeStore
    @ObservedObject private var storage: StorageModel

    init(state: AppState) {
        self.state = state
        monitor = state.monitor
        themeStore = state.themeStore
        storage = state.storage
    }

    private var theme: Theme { themeStore.theme }
    private var sys: SystemStats { monitor.system }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "Overview", subtitle: "\(MachineInfo.summary) · \(SystemInfo.osVersion) · up \(SystemInfo.uptime)")

                HStack(alignment: .top, spacing: 14) {
                    MetricCard(title: "CPU", icon: "cpu", percent: sys.cpuPercent,
                               detail: "\(ProcessInfo.processInfo.activeProcessorCount) cores",
                               history: monitor.cpuHistory, color: theme.level(sys.cpuPercent))
                    MetricCard(title: "Memory", icon: "memorychip", percent: sys.ramPercent,
                               detail: "\(Fmt.bytes(sys.ramUsedBytes)) of \(Fmt.compact(sys.ramTotalBytes))",
                               history: monitor.ramHistory, color: theme.level(sys.ramPercent))
                    diskCard
                }

                HStack(alignment: .top, spacing: 14) {
                    topAppsCard
                    actionsCard
                        .frame(width: 300)
                }
            }
            .padding(24)
        }
    }

    // MARK: Disk

    private var diskCard: some View {
        let free = sys.diskTotalBytes &- sys.diskUsedBytes
        let color = theme.level(sys.diskPercent, warnAt: 85, dangerAt: 95)
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "Disk", icon: "internaldrive")
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(Int(sys.diskPercent.rounded()))")
                        .font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("% used").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.primary.opacity(0.08))
                        Capsule().fill(color).frame(width: max(4, geo.size.width * min(1, sys.diskPercent / 100)))
                    }
                }
                .frame(height: 8)
                HStack {
                    Text("\(Fmt.compact(free)) free").foregroundStyle(free < 10_737_418_240 ? .red : .primary)
                    Spacer()
                    Text("of \(Fmt.compact(sys.diskTotalBytes))").foregroundStyle(.secondary)
                }
                .font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                Spacer(minLength: 0)
                Button { state.go(.storage) } label: {
                    Label(storage.reclaimableTotal > 0
                          ? "Free up \(Fmt.compact(UInt64(storage.reclaimableTotal)))"
                          : "Find what to clean", systemImage: "sparkles")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            }
        }
        .frame(height: 196)
    }

    // MARK: Top apps

    private var topAppsCard: some View {
        let top = Array(monitor.processes.prefix(6))
        let maxMem = Double(top.first?.memoryBytes ?? 1)
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    CardTitle(title: "Heaviest apps", icon: "chart.bar.xaxis")
                    Spacer()
                    Button("See all") { state.go(.activity) }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11, weight: .medium))
                }
                if top.isEmpty {
                    Text("Reading processes…").font(.system(size: 12)).foregroundStyle(.tertiary)
                        .padding(.vertical, 20)
                } else {
                    VStack(spacing: 8) {
                        ForEach(top) { p in
                            HStack(spacing: 10) {
                                Image(nsImage: IconLoader.icon(for: p.iconPath))
                                    .resizable().frame(width: 20, height: 20)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(p.name).font(.system(size: 12.5)).lineLimit(1)
                                        Spacer()
                                        if p.cpuPercent >= 1 {
                                            Text(String(format: "%.0f%% CPU", p.cpuPercent))
                                                .font(.system(size: 10, design: .rounded)).foregroundStyle(.secondary)
                                        }
                                        Text(Fmt.bytes(p.memoryBytes))
                                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                            .frame(width: 62, alignment: .trailing)
                                    }
                                    .monospacedDigit()
                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(.primary.opacity(0.06))
                                            Capsule().fill(theme.accent.opacity(0.75))
                                                .frame(width: max(3, geo.size.width * Double(p.memoryBytes) / maxMem))
                                        }
                                    }
                                    .frame(height: 4)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Actions

    private var actionsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                CardTitle(title: "Maintenance", icon: "wrench.and.screwdriver")
                    .padding(.bottom, 4)
                ActionRow(icon: "sparkles", tint: .green, title: "Clean up disk",
                          detail: storage.phase == .done
                            ? "\(Fmt.compact(UInt64(max(0, storage.reclaimableTotal)))) of caches & junk found"
                            : "Caches, logs, build junk, Trash") { state.go(.storage) }
                ActionRow(icon: "xmark.bin", tint: .red, title: "Uninstall apps",
                          detail: "Remove apps with all their leftovers") { state.go(.uninstall) }
                ActionRow(icon: "square.stack.3d.up", tint: theme.accent, title: "Running apps",
                          detail: "\(monitor.processes.filter(\.isApp).count) open · quit what you don’t need") { state.go(.activity) }
            }
        }
    }
}

// MARK: - Building blocks (shared by the main-window pages)

struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 24, weight: .bold, design: .rounded))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            trailing
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
    }
}

struct CardTitle: View {
    let title: String
    let icon: String
    var body: some View {
        Label(title, systemImage: icon)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}

/// A live percentage with its recent history drawn underneath.
private struct MetricCard: View {
    let title: String
    let icon: String
    let percent: Double
    let detail: String
    let history: [Double]
    let color: Color

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                CardTitle(title: title, icon: icon)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(Int(percent.rounded()))")
                        .font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText())
                    Text("%").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                    Text(detail).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Chart {
                    ForEach(Array(history.enumerated()), id: \.offset) { i, v in
                        let x = i + (Monitor.historyLength - history.count)
                        AreaMark(x: .value("t", x), y: .value("%", v))
                            .foregroundStyle(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.02)],
                                                            startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("t", x), y: .value("%", v))
                            .foregroundStyle(color)
                            .lineStyle(StrokeStyle(lineWidth: 1.6))
                            .interpolationMethod(.monotone)
                    }
                }
                .chartXScale(domain: 0...(Monitor.historyLength - 1))
                .chartYScale(domain: 0...100)
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(values: [0, 50, 100]) { _ in
                        AxisGridLine().foregroundStyle(.primary.opacity(0.08))
                    }
                }
                Text("Last 3 minutes").font(.system(size: 9.5)).foregroundStyle(.tertiary)
            }
        }
        .frame(height: 196)
    }
}

private struct ActionRow: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.14)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12.5, weight: .semibold))
                    Text(detail).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hovering ? Color.primary.opacity(0.06) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

enum SystemInfo {
    static let osVersion: String = {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
    }()

    static var uptime: String {
        let s = Int(ProcessInfo.processInfo.systemUptime)
        let d = s / 86_400, h = (s % 86_400) / 3600, m = (s % 3600) / 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }
}
