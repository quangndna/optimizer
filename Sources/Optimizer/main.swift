import AppKit
import SwiftUI

/// Menu-bar-only system monitor. No dock icon (LSUIElement in Info.plist),
/// no main window — everything lives in the status bar + dropdown panel.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let controller = MenuBarController()
        controller.install()
        menuBar = controller
        // Launched by hand (Finder, Spotlight, Dock) rather than at login:
        // show the window, since the menu bar item can hide behind the notch.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--open-window") {
            let section = i + 1 < args.count ? AppSection(rawValue: args[i + 1]) : nil
            controller.openMain(section)
        } else if args.contains("--open-uninstall") {
            controller.openMain(.uninstall)
        } else if !Self.launchedAsLoginItem {
            controller.openMain()
        }
    }

    /// Opening the app again while it runs brings the main window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        menuBar?.openMain()
        return false
    }

    private static var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == kAEOpenApplication
            && event.paramDescriptor(forKeyword: keyAELaunchedAsLogInItem)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}


// Render each cosmic theme's panel to <dir>/<id>.png for visual comparison.
if let idx = CommandLine.arguments.firstIndex(of: "--render-themes"),
   idx + 1 < CommandLine.arguments.count {
    let dir = CommandLine.arguments[idx + 1]
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        for theme in Theme.all {
            let monitor = Monitor()
            monitor.loadPreviewData()
            // Frosted glass needs something behind it to frost — render the panel
            // over a stand-in wallpaper so the translucency is visible.
            let preview = ZStack {
                WallpaperBackdrop()
                PanelView(monitor: monitor, themeStore: ThemeStore(theme: theme), onQuit: {}).padding(22)
            }
            .frame(width: 364, height: 429)
            let host = NSHostingView(rootView: preview)
            host.frame = NSRect(x: 0, y: 0, width: 364, height: 429)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.contentView = host
            window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
            window.orderFront(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: URL(fileURLWithPath: "\(dir)/\(theme.id).png"))
                    print("wrote \(dir)/\(theme.id).png")
                }
            }
        }
    }
    exit(0)
}

// Render the app icon to a 1024px PNG: `Optimizer --render-icon <out.png>`.
if let idx = CommandLine.arguments.firstIndex(of: "--render-icon"),
   idx + 1 < CommandLine.arguments.count {
    let outPath = CommandLine.arguments[idx + 1]
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let host = NSHostingView(rootView: IconView())
        host.frame = NSRect(x: 0, y: 0, width: 1024, height: 1024)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: URL(fileURLWithPath: outPath))
                print("wrote \(outPath)")
            }
        }
    }
    exit(0)
}

// Headless UI render: `Optimizer --render-panel <out.png> [themeId]` renders the
// dropdown panel with representative data — verify the design without Screen
// Recording permission.
if let idx = CommandLine.arguments.firstIndex(of: "--render-panel"),
   idx + 1 < CommandLine.arguments.count {
    let outPath = CommandLine.arguments[idx + 1]
    let theme = idx + 2 < CommandLine.arguments.count
        ? Theme.byId(CommandLine.arguments[idx + 2]) : Theme.vercel
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let monitor = Monitor()
        monitor.loadPreviewData()
        // Optional 4th argument: activity | storage | uninstall (live data).
        let tabArg = idx + 3 < CommandLine.arguments.count ? PanelTab(rawValue: CommandLine.arguments[idx + 3]) : nil
        let store = ThemeStore(theme: theme)
        let state = AppState(monitor: monitor, themeStore: store)
        if let tabArg {
            UserDefaults.standard.set(tabArg.rawValue, forKey: "panelTab")
            if tabArg == .storage { state.storage.quickScan() }
            if tabArg == .uninstall {
                state.uninstall.loadApps()
                if CommandLine.arguments.count > idx + 4,
                   let app = AppUninstaller.makeApp(URL(fileURLWithPath: CommandLine.arguments[idx + 4])) {
                    state.uninstall.select(app)
                }
            }
            let deadline = Date().addingTimeInterval(30)
            while Date() < deadline && (state.storage.quickScanning || state.uninstall.loadingApps
                                        || state.uninstall.scanningLeftovers) {
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            }
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        }
        let host = NSHostingView(rootView: PanelView(monitor: monitor, themeStore: store, onQuit: {},
                                                     state: tabArg == nil ? nil : state))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)

        // Render inside an offscreen window so SwiftUI lays out + draws.
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))

        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: URL(fileURLWithPath: outPath))
                print("wrote \(outPath) (\(Int(host.bounds.width))×\(Int(host.bounds.height)))")
            }
        }
    }
    exit(0)
}

// Headless UI render of the Storage window with representative data.
if let idx = CommandLine.arguments.firstIndex(of: "--render-storage"),
   idx + 1 < CommandLine.arguments.count {
    let outPath = CommandLine.arguments[idx + 1]
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let model = StorageModel()
        let home = FileManager.default.homeDirectoryForCurrentUser
        func node(_ name: String, _ gb: Double, dir: Bool = true) -> DiskNode {
            DiskNode(url: home.appendingPathComponent(name), name: name,
                     isDirectory: dir, size: Int64(gb * 1_073_741_824))
        }
        let root = DiskNode(url: home, name: "Home", isDirectory: true,
                            size: Int64(312.0 * 1_073_741_824), children: [
            node("Library", 124), node("Movies", 78), node("Downloads", 46),
            node("Developer", 34), node("Documents", 18),
            DiskNode(url: home, name: "240 smaller items", isDirectory: false,
                     size: Int64(12.0 * 1_073_741_824), isAggregate: true)
        ])
        model.navStack = [root]
        model.capacity = (used: Int64(456.0 * 1_073_741_824),
                          total: Int64(494.0 * 1_073_741_824),
                          free: Int64(8.0 * 1_073_741_824))
        model.reclaimables = [
            Reclaimable(id: "derived", title: "Xcode DerivedData",
                        note: "Rebuilt automatically on next build",
                        url: home, size: Int64(41.0 * 1_073_741_824), action: .delete),
            Reclaimable(id: "snapshots", title: "Time Machine local snapshots (6)",
                        note: "Hidden copies macOS keeps on disk — often frees the 'missing' space",
                        url: nil, size: 0, action: .deleteSnapshots,
                        snapshotDates: ["2026-06-14-120000"]),
            Reclaimable(id: "caches", title: "App caches",
                        note: "Apps rebuild caches as needed",
                        url: home, size: Int64(8.6 * 1_073_741_824), action: .delete),
            Reclaimable(id: "node_modules", title: "node_modules (37 folders)",
                        note: "Delete per-project when idle; npm install restores",
                        url: home, size: Int64(15.2 * 1_073_741_824), action: .reveal),
            Reclaimable(id: "trash", title: "Trash",
                        note: "Permanently removes trashed items",
                        url: home, size: Int64(3.1 * 1_073_741_824), action: .emptyTrash)
        ]
        model.phase = .done
        let host = NSHostingView(rootView: StorageView(model: model, themeStore: ThemeStore(theme: .vercel)))
        host.frame = NSRect(x: 0, y: 0, width: 720, height: 640)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: URL(fileURLWithPath: outPath))
                print("wrote \(outPath)")
            }
        }
    }
    exit(0)
}

// Headless render of the main window on live data:
// `Optimizer --render-main <out.png> [overview|activity|storage|uninstall] [/Applications/X.app]`.
if let idx = CommandLine.arguments.firstIndex(of: "--render-main"),
   idx + 1 < CommandLine.arguments.count {
    let args = CommandLine.arguments
    let outPath = args[idx + 1]
    let section = idx + 2 < args.count ? (AppSection(rawValue: args[idx + 2]) ?? .overview) : .overview
    let appPath = idx + 3 < args.count ? args[idx + 3] : nil
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let monitor = Monitor()
        monitor.windowVisible = true
        for _ in 0..<12 {   // build up a little history
            monitor.refresh()
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        }
        let state = AppState(monitor: monitor, themeStore: ThemeStore(theme: .vercel))
        state.go(section)
        if let appPath { state.openUninstaller(forBundleAt: appPath) }
        let deadline = Date().addingTimeInterval(section == .storage ? 90 : 15)
        while Date() < deadline && (state.uninstall.loadingApps || state.uninstall.scanningLeftovers
                                    || state.storage.phase == .scanning) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        let host = NSHostingView(rootView: MainView(state: state))
        host.frame = NSRect(x: 0, y: 0, width: 1040, height: 680)
        let window = NSWindow(contentRect: host.frame,
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: URL(fileURLWithPath: outPath))
                print("wrote \(outPath)")
            }
        }
    }
    exit(0)
}

// Quit a running app's whole group the way the Running Apps page does:
// `Optimizer --quit-app <AppName> [--force]`.
if let idx = CommandLine.arguments.firstIndex(of: "--quit-app"),
   idx + 1 < CommandLine.arguments.count {
    let name = CommandLine.arguments[idx + 1]
    let force = CommandLine.arguments.contains("--force")
    MainActor.assumeIsolated {
        let sampler = ProcessSampler()
        guard let group = sampler.sample().first(where: { $0.name == name }) else {
            print("not running: \(name)"); exit(1)
        }
        print("\(name): \(group.pids.count) processes, asked \(sampler.kill(group, force: force)) to quit")
        RunLoop.main.run(until: Date().addingTimeInterval(4))
    }
    exit(0)
}

// List removable apps: `Optimizer --list-apps`.
if CommandLine.arguments.contains("--list-apps") {
    for app in AppUninstaller.installedApps() {
        print("\(app.name)  [\(app.bundleId ?? "no bundle id")]  \(app.url.path)")
    }
    exit(0)
}

// Show what uninstalling would remove, without touching anything:
// `Optimizer --leftovers /Applications/Some.app`.
if let idx = CommandLine.arguments.firstIndex(of: "--leftovers"),
   idx + 1 < CommandLine.arguments.count {
    let url = URL(fileURLWithPath: CommandLine.arguments[idx + 1])
    guard let app = AppUninstaller.makeApp(url) else { print("not an .app: \(url.path)"); exit(1) }
    print("\(app.name)  [\(app.bundleId ?? "no bundle id")]  protected: \(AppUninstaller.isProtected(app))")
    print(String(format: "%10@  %@", Fmt.bytes(UInt64(AppUninstaller.itemSize(url))) as NSString, "Application  " + url.path))
    for l in AppUninstaller.leftovers(for: app, installed: AppUninstaller.installedApps()) {
        let tag = l.match == .appName ? " (by name)" : ""
        print(String(format: "%10@  %@", Fmt.bytes(UInt64(max(0, l.size))) as NSString, "\(l.category)\(tag)  \(l.url.path)"))
    }
    exit(0)
}

// Headless render of the Uninstall window with an app selected:
// `Optimizer --render-uninstall <out.png> [/Applications/Some.app]`.
if let idx = CommandLine.arguments.firstIndex(of: "--render-uninstall"),
   idx + 1 < CommandLine.arguments.count {
    let outPath = CommandLine.arguments[idx + 1]
    let appPath = idx + 2 < CommandLine.arguments.count ? CommandLine.arguments[idx + 2] : nil
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let model = UninstallModel()
        model.loadApps()
        if let appPath, let target = AppUninstaller.makeApp(URL(fileURLWithPath: appPath)) {
            model.select(target)
        }
        // Let the background listing and leftover scan finish.
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline && (model.loadingApps || model.scanningLeftovers) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        let host = NSHostingView(rootView: UninstallView(model: model, themeStore: ThemeStore(theme: .vercel)))
        host.frame = NSRect(x: 0, y: 0, width: 820, height: 580)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: URL(fileURLWithPath: outPath))
                print("wrote \(outPath)")
            }
        }
    }
    exit(0)
}

// Verify the real home scan end-to-end: `Optimizer --scan-home`.
if CommandLine.arguments.contains("--scan-home") {
    let scanner = DiskScanner()
    let start = ProcessInfo.processInfo.systemUptime
    let recl = scanner.computeReclaimables()
    let root = scanner.scanHome()
    let elapsed = ProcessInfo.processInfo.systemUptime - start
    print(String(format: "scanned %@ in %.1fs (permission errors: %@)",
                 Fmt.bytes(UInt64(max(0, scanner.bytesScanned))), elapsed,
                 scanner.hadPermissionError ? "yes" : "no"))
    print("--- largest in home ---")
    for c in root.children.prefix(8) {
        print(String(format: "%10@  %@", Fmt.bytes(UInt64(max(0, c.size))) as NSString, c.name))
    }
    print("--- reclaimable ---")
    for r in recl { print(String(format: "%10@  %@", Fmt.bytes(UInt64(max(0, r.size))) as NSString, r.title)) }
    if let nm = scanner.nodeModulesSummary() {
        print(String(format: "%10@  %@", Fmt.bytes(UInt64(max(0, nm.size))) as NSString, nm.title))
    }
    exit(0)
}

// Verify the scanner's byte math against `du`: `Optimizer --scan-test <path>`.
if let idx = CommandLine.arguments.firstIndex(of: "--scan-test"),
   idx + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[idx + 1]
    let scanner = DiskScanner()
    let bytes = scanner.directorySize(URL(fileURLWithPath: path))
    print("\(path): \(Fmt.bytes(UInt64(max(0, bytes)))) (\(bytes) bytes)")
    exit(0)
}

// Preview every menu bar style at the three status levels, on dark and light
// menu bars: `Optimizer --render-menubar-options <out.png>`.
if let idx = CommandLine.arguments.firstIndex(of: "--render-menubar-options"),
   idx + 1 < CommandLine.arguments.count {
    let outPath = CommandLine.arguments[idx + 1]
    MainActor.assumeIsolated {
        let scale: CGFloat = 3
        let labelW: CGFloat = 170, colW: CGFloat = 92, rowH: CGFloat = 30
        let samples: [(Double, StatusLevel, Double, StatusLevel, String)] = [
            (62, .normal, 30, .normal, "Normal"), (79, .warning, 72, .warning, "Warning"),
            (94, .critical, 95, .critical, "Critical")]
        let styles = MenuBarStyle.allCases
        let w = labelW + colW * 6 + 10
        let h = rowH * CGFloat(styles.count + 1)
        let img = NSImage(size: NSSize(width: w * scale, height: h * scale))
        img.lockFocus()
        NSGraphicsContext.current?.cgContext.scaleBy(x: scale, y: scale)
        NSColor(white: 0.97, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
        let hdr: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.darkGray]
        ("Dark menu bar" as NSString).draw(at: NSPoint(x: labelW + colW * 1.5 - 35, y: h - rowH + 9), withAttributes: hdr)
        ("Light menu bar" as NSString).draw(at: NSPoint(x: labelW + colW * 4.5 - 38, y: h - rowH + 9), withAttributes: hdr)
        for (r, style) in styles.enumerated() {
            let y = h - rowH * CGFloat(r + 2)
            (style.label as NSString).draw(at: NSPoint(x: 10, y: y + 8), withAttributes:
                [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.black])
            for (half, name) in [NSAppearance.Name.darkAqua, .aqua].enumerated() {
                NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                    let x0 = labelW + CGFloat(half) * colW * 3
                    (name == .darkAqua ? NSColor(white: 0.14, alpha: 1) : NSColor(white: 0.90, alpha: 1)).setFill()
                    NSRect(x: x0, y: y + 2, width: colW * 3 - 4, height: rowH - 4).fill()
                    for (c, smp) in samples.enumerated() {
                        let icon = MenuBarIcon.image(style: style, percent: smp.0, level: smp.1,
                                                     cpuPercent: smp.2, cpuLevel: smp.3)
                        icon.draw(in: NSRect(x: x0 + CGFloat(c) * colW + 10, y: y + (rowH - icon.size.height) / 2,
                                             width: icon.size.width, height: icon.size.height))
                    }
                }
            }
        }
        img.unlockFocus()
        if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: outPath))
            print("wrote \(outPath)")
        }
    }
    exit(0)
}

// Headless verification path: `Optimizer --selftest` prints one sample and exits.
// Used to validate the Mach/libproc math against `top`/`vm_stat` without a UI.
if CommandLine.arguments.contains("--selftest") {
    MainActor.assumeIsolated {
        let sys = SystemSampler()
        let proc = ProcessSampler()
        _ = sys.sample(); _ = proc.sample()   // prime CPU/footprint deltas
        Thread.sleep(forTimeInterval: 1.0)
        let s = sys.sample()
        let groups = proc.sample()
        print(String(format: "CPU: %.1f%%", s.cpuPercent))
        print("RAM: \(Fmt.bytes(s.ramUsedBytes)) / \(Fmt.bytes(s.ramTotalBytes)) " +
              String(format: "(%.1f%%)", s.ramPercent))
        print("SSD: \(Fmt.bytes(s.diskUsedBytes)) / \(Fmt.bytes(s.diskTotalBytes)) " +
              String(format: "(%.1f%%)", s.diskPercent))
        print("--- top apps by memory ---")
        for g in groups {
            print(String(format: "%-28@  %@  cpu %.0f%%",
                         g.name as NSString, Fmt.bytes(g.memoryBytes), g.cpuPercent))
        }
    }
    exit(0)
}

// Top-level `let` retains the delegate for the program's lifetime
// (NSApplication.delegate is a weak reference).
let appDelegate = MainActor.assumeIsolated { AppDelegate() }
MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.delegate = appDelegate
    app.run()
}
