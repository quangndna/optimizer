import Foundation
import Combine

/// The observable state shared between the menu-bar item and the panel.
/// System stats refresh every tick; processes refresh only while the panel
/// is open (set `processesActive`).
@MainActor
final class Monitor: ObservableObject {
    @Published private(set) var system: SystemStats = .zero
    /// macOS's own memory-pressure level (what Activity Monitor colours by).
    /// A high RAM % is normal on macOS — it uses free memory as cache — so
    /// status colours follow pressure, not the percentage.
    @Published private(set) var memoryPressure: StatusLevel = .normal
    /// Every app/process group the user can see, heaviest memory first.
    @Published private(set) var processes: [ProcGroup] = []
    /// Recent CPU and memory %, oldest first, one sample per refresh.
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var ramHistory: [Double] = []
    static let historyLength = 90   // 3 minutes at the 2 s cadence

    /// The menu-bar panel's short list.
    var topProcesses: [ProcGroup] { Array(processes.prefix(8)) }

    /// Process sampling runs only while the panel or the main window is open,
    /// to stay idle-cheap.
    var panelVisible = false
    var windowVisible = false
    var processesActive: Bool { panelVisible || windowVisible }

    private let systemSampler = SystemSampler()
    private let processSampler = ProcessSampler()

    func refresh() {
        system = systemSampler.sample()
        memoryPressure = Self.readMemoryPressure()
        cpuHistory = Array((cpuHistory + [system.cpuPercent]).suffix(Self.historyLength))
        ramHistory = Array((ramHistory + [system.ramPercent]).suffix(Self.historyLength))
        if processesActive {
            processes = processSampler.sample()
        }
    }

    /// kern.memorystatus_vm_pressure_level: 1 normal, 2 warning, 4 critical.
    static func readMemoryPressure() -> StatusLevel {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return .normal }
        switch level {
        case 4...: return .critical
        case 2...: return .warning
        default: return .normal
        }
    }

    /// Force a process sample immediately (used when the panel opens).
    func refreshProcesses() {
        processes = processSampler.sample()
    }

    /// Seeds representative values for offscreen UI rendering (`--render-panel`).
    func loadPreviewData() {
        system = SystemStats(cpuPercent: 42, ramUsedBytes: 20_080_000_000,
                             ramTotalBytes: 38_654_705_664,
                             diskUsedBytes: 456_000_000_000, diskTotalBytes: 494_000_000_000)
        func g(_ name: String, _ mb: Double, _ cpu: Double, _ path: String) -> ProcGroup {
            ProcGroup(id: name, name: name, memoryBytes: UInt64(mb * 1_048_576),
                      cpuPercent: cpu, pids: [1], iconPath: path)
        }
        processes = [
            g("Mandeck", 15700, 4, "/Applications/Slack.app"),
            g("Code", 3270, 18, "/Applications/Visual Studio Code.app"),
            g("Slack", 686, 2, "/Applications/Slack.app"),
            g("Finder", 496, 0, "/System/Library/CoreServices/Finder.app"),
            g("Notes", 110, 0, "/System/Applications/Notes.app")
        ]
        cpuHistory = (0..<Self.historyLength).map { i -> Double in
            let t = Double(i)
            return 35.0 + 18.0 * sin(t / 6.0) + Double(i % 7)
        }
        ramHistory = (0..<Self.historyLength).map { i -> Double in 50.0 + 4.0 * sin(Double(i) / 15.0) }
    }

    @discardableResult
    func kill(_ group: ProcGroup, force: Bool) -> Int {
        let n = processSampler.kill(group, force: force)
        // Optimistically drop it so the UI feels responsive.
        processes.removeAll { $0.id == group.id }
        return n
    }
}

/// Byte formatting shared by the UI.
enum Fmt {
    static func bytes(_ b: UInt64) -> String {
        let gb = Double(b) / 1_073_741_824
        if gb >= 1 { return String(format: "%.1f GB", gb) }
        let mb = Double(b) / 1_048_576
        return String(format: "%.0f MB", mb)
    }

    /// Coarser form for tight spots, e.g. "27 GB".
    static func compact(_ b: UInt64) -> String {
        let gb = Double(b) / 1_073_741_824
        if gb >= 1 { return String(format: "%.0f GB", gb) }
        return String(format: "%.0f MB", Double(b) / 1_048_576)
    }
}
