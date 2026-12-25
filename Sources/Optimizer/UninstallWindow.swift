import AppKit
import SwiftUI

// MARK: - Model

/// Drives the Uninstall window: the list of installed apps, the leftovers of the
/// selected one, and the remove-to-Trash action.
@MainActor
final class UninstallModel: ObservableObject {
    /// One row in the "will be removed" list: the app bundle or a leftover.
    struct Item: Identifiable, Hashable {
        var id: String { url.path }
        let url: URL
        let title: String
        let category: String
        let size: Int64
        let isBundle: Bool
        let byName: Bool    // matched on the app's name, not its bundle id
    }

    struct Outcome {
        let appName: String
        let freed: Int64
        let trashedCount: Int
        let failed: [(url: URL, reason: String)]
        let quitFailed: Bool
    }

    @Published var apps: [InstalledApp] = []
    @Published var loadingApps = false
    @Published var search = ""
    @Published var sortBySize = false

    @Published var selected: InstalledApp?
    @Published var items: [Item] = []
    @Published var checked: Set<String> = []
    @Published var scanningLeftovers = false
    @Published var removing = false
    @Published var outcome: Outcome?

    private var leftoverToken = UUID()

    var visibleApps: [InstalledApp] {
        let q = search.trimmingCharacters(in: .whitespaces)
        let list = q.isEmpty ? apps : apps.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || ($0.bundleId?.localizedCaseInsensitiveContains(q) ?? false)
        }
        return sortBySize ? list.sorted { $0.size > $1.size } : list
    }

    var checkedSize: Int64 {
        items.filter { checked.contains($0.id) }.reduce(Int64(0)) { $0 + $1.size }
    }

    var leftoverSize: Int64 {
        items.filter { !$0.isBundle }.reduce(Int64(0)) { $0 + $1.size }
    }

    // MARK: Loading

    func loadApps() {
        loadingApps = true
        Task.detached(priority: .userInitiated) {
            let found = AppUninstaller.installedApps()
            await MainActor.run {
                self.apps = found
                self.loadingApps = false
                if let sel = self.selected, !found.contains(where: { $0.id == sel.id }) {
                    self.selected = nil
                    self.items = []
                }
            }
            // Sizes are slower — fill them in afterwards so the list shows at once.
            await withTaskGroup(of: (String, Int64).self) { group in
                for app in found {
                    group.addTask { (app.id, AppUninstaller.itemSize(app.url)) }
                }
                for await (id, size) in group {
                    await MainActor.run {
                        if let i = self.apps.firstIndex(where: { $0.id == id }) { self.apps[i].size = size }
                    }
                }
            }
        }
    }

    func select(_ app: InstalledApp) {
        guard selected?.id != app.id else { return }
        selected = app
        outcome = nil
        items = []
        checked = []
        scanningLeftovers = true
        let token = UUID()
        leftoverToken = token

        let known = apps
        Task.detached(priority: .userInitiated) {
            let installed = known.isEmpty ? AppUninstaller.installedApps() : known
            let bundleSize = AppUninstaller.itemSize(app.url)
            let leftovers = AppUninstaller.leftovers(for: app, installed: installed)
            await MainActor.run {
                guard self.leftoverToken == token else { return }
                var rows = [Item(url: app.url, title: app.url.lastPathComponent,
                                 category: "Application", size: bundleSize,
                                 isBundle: true, byName: false)]
                rows += leftovers.map {
                    Item(url: $0.url, title: $0.url.lastPathComponent, category: $0.category,
                         size: $0.size, isBundle: false, byName: $0.match == .appName)
                }
                self.items = rows
                self.checked = Set(rows.map(\.id))
                self.scanningLeftovers = false
            }
        }
    }

    func toggle(_ item: Item) {
        if checked.contains(item.id) { checked.remove(item.id) } else { checked.insert(item.id) }
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Removing

    func uninstall() {
        guard let app = selected, !removing else { return }
        let targets = items.filter { checked.contains($0.id) }
        guard !targets.isEmpty else { return }
        let removesBundle = targets.contains(where: \.isBundle)
        let isRunning = !AppUninstaller.runningInstances(of: app).isEmpty

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = removesBundle
            ? "Uninstall \(app.name)?"
            : "Remove \(targets.count) leftover item\(targets.count == 1 ? "" : "s") of \(app.name)?"
        var info = "\(targets.count) item\(targets.count == 1 ? "" : "s") (\(Fmt.bytes(UInt64(max(0, checkedSize))))) will be moved to the Trash. You can put them back from the Trash until you empty it."
        if isRunning && removesBundle {
            info += "\n\n\(app.name) is running and will be quit first. Unsaved work in it may be lost."
        }
        alert.informativeText = info
        alert.addButton(withTitle: removesBundle ? "Uninstall" : "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)   // may be asked from the menu-bar panel
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        removing = true
        Task {
            var quitFailed = false
            if removesBundle && isRunning {
                quitFailed = !(await AppUninstaller.quit(app))
            }
            let urls = targets.map(\.url)
            let sizes = Dictionary(uniqueKeysWithValues: targets.map { ($0.url, $0.size) })
            let result: AppUninstaller.TrashResult
            if quitFailed {
                // Don't pull files out from under an app that refused to quit.
                result = .init(trashed: [], failed: urls.map { (url: $0, reason: "\(app.name) is still running") })
            } else {
                result = await Task.detached { AppUninstaller.moveToTrash(urls) }.value
            }
            let freed = result.trashed.reduce(Int64(0)) { $0 + (sizes[$1] ?? 0) }

            self.removing = false
            self.outcome = Outcome(appName: app.name, freed: freed, trashedCount: result.trashed.count,
                                   failed: result.failed, quitFailed: quitFailed)
            let gone = Set(result.trashed.map(\.path))
            self.items.removeAll { gone.contains($0.id) }
            self.checked.subtract(gone)
            if gone.contains(app.url.path) {
                self.apps.removeAll { $0.id == app.id }
            }
        }
    }
}
