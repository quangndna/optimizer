import AppKit
import SwiftUI

/// Owns the status-bar item, the live title, the refresh timer, and the
/// dropdown panel. Keeps process sampling off until the panel is shown.
@MainActor
final class MenuBarController: NSObject, NSWindowDelegate {
    private let monitor = Monitor()
    private let themeStore = ThemeStore()
    private var statusItem: NSStatusItem?
    private var panel: NSPanel?
    private var outsideClickMonitor: Any?
    private var timer: Timer?
    private lazy var state = AppState(monitor: monitor, themeStore: themeStore)
    private lazy var mainWindow = MainWindowController(state: state)

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.action = #selector(togglePanel)
            button.target = self
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        }
        statusItem = item

        // Prime two samples so CPU deltas are valid, then start the cadence.
        monitor.refresh()
        tick()
        let t = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        monitor.refresh()
        updateTitle()
    }

    private func updateTitle() {
        guard let button = statusItem?.button else { return }
        let sys = monitor.system

        // A ring filled to the memory %, plus the number. Ring colour follows
        // macOS memory pressure: green normal, orange warning, red critical.
        let ramLevel = monitor.memoryPressure
        let ringColor: NSColor = switch ramLevel {
        case .normal: .systemGreen
        case .warning: .systemOrange
        case .critical: .systemRed
        }
        button.image = MenuBarIcon.image(style: .ringPercent, percent: sys.ramPercent, level: ramLevel,
                                         tint: ringColor)
        button.imagePosition = .imageOnly
        button.title = ""

        let free = sys.diskTotalBytes &- sys.diskUsedBytes
        button.toolTip = "Memory \(Int(sys.ramPercent.rounded()))% · \(Fmt.bytes(sys.ramUsedBytes)) of \(Fmt.compact(sys.ramTotalBytes)) · pressure \(ramLevel.name)\n"
            + "CPU \(Int(sys.cpuPercent.rounded()))%\n"
            + "Disk \(Fmt.compact(free)) free of \(Fmt.compact(sys.diskTotalBytes))"
    }

    /// Opens the main window, optionally on a given section.
    func openMain(_ section: AppSection? = nil) { mainWindow.show(section) }

    // MARK: Panel

    @objc private func togglePanel() {
        if let panel, panel.isVisible {
            dismissPanel()
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        monitor.panelVisible = true
        monitor.refreshProcesses()

        let view = PanelView(monitor: monitor, themeStore: themeStore, onQuit: { [weak self] in
            self?.dismissPanel()
            NSApp.terminate(nil)
        }, onOpenStorage: { [weak self] in
            self?.dismissPanel()
            self?.mainWindow.show(.storage)
        }, onOpenMain: { [weak self] in
            self?.dismissPanel()
            self?.mainWindow.show()
        }, state: state, onOpenSection: { [weak self] section in
            self?.dismissPanel()
            self?.mainWindow.show(section)
        })
        let hosting = NSHostingView(rootView: view)
        hosting.setFrameSize(hosting.fittingSize)

        let newPanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.level = .floating
        newPanel.contentView = hosting
        newPanel.isFloatingPanel = true
        newPanel.hidesOnDeactivate = false
        newPanel.delegate = self

        if let button = statusItem?.button, let win = button.window {
            let frame = win.convertToScreen(button.frame)
            let size = hosting.fittingSize
            let x = frame.midX - size.width / 2
            let y = frame.minY - size.height - 6
            newPanel.setFrameOrigin(NSPoint(x: x, y: y))
        }

        newPanel.orderFrontRegardless()
        panel = newPanel

        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            self?.dismissPanel()
        }
    }

    private func dismissPanel() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
        panel?.orderOut(nil)
        panel = nil
        monitor.panelVisible = false
    }
}
