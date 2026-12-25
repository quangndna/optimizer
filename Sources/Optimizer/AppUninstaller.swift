import AppKit
import Foundation

/// An app bundle found in /Applications or ~/Applications.
struct InstalledApp: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let name: String
    let bundleId: String?
    let version: String?
    var size: Int64 = 0
}

/// A file or folder an app left behind in ~/Library.
struct Leftover: Identifiable, Hashable {
    enum Match: Hashable { case bundleId, appName }
    var id: String { url.path }
    let url: URL
    let category: String
    let size: Int64
    let match: Match
}

/// Finds apps and the support files they scatter around ~/Library, and removes
/// them by moving everything to the Trash (never a hard delete, so mistakes can
/// be undone from Finder).
///
/// Matching is deliberately conservative: an item counts as a leftover only if
/// its name *is* the app's bundle id (optionally with a known suffix like
/// `.plist` or `.savedState`), or — in a few folders where apps use their
/// display name — exactly the app's name. Nothing is searched outside the
/// user's home, so admin rights are never needed.
enum AppUninstaller {

    // MARK: Listing apps

    static func installedApps() -> [InstalledApp] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let roots = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/Applications/Utilities"),
            home.appendingPathComponent("Applications"),
        ]

        var seen = Set<String>()
        var apps: [InstalledApp] = []

        func consider(_ url: URL) {
            let path = url.resolvingSymlinksInPath().path
            guard !seen.contains(path) else { return }
            seen.insert(path)
            guard let app = makeApp(url), !isProtected(app) else { return }
            apps.append(app)
        }

        for root in roots {
            guard let entries = try? fm.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]) else { continue }
            for entry in entries {
                if entry.pathExtension == "app" {
                    consider(entry)
                } else if entry.lastPathComponent != "Utilities",
                          (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                          let inner = try? fm.contentsOfDirectory(
                            at: entry, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    // Vendor folders such as "/Applications/Adobe Photoshop 2026/".
                    for sub in inner where sub.pathExtension == "app" { consider(sub) }
                }
            }
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func makeApp(_ url: URL) -> InstalledApp? {
        guard url.pathExtension == "app" else { return nil }
        let bundle = Bundle(url: url)
        let info = bundle?.infoDictionary ?? [:]
        let fileName = url.deletingPathExtension().lastPathComponent
        let display = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String) ?? fileName
        return InstalledApp(
            url: url,
            name: display.isEmpty ? fileName : display,
            bundleId: bundle?.bundleIdentifier,
            version: info["CFBundleShortVersionString"] as? String)
    }

    /// Apple's own apps (sealed system volume, re-installed by macOS) and this
    /// app itself are never offered for removal.
    static func isProtected(_ app: InstalledApp) -> Bool {
        if let bid = app.bundleId {
            if bid.lowercased().hasPrefix("com.apple.") { return true }
            if bid == Bundle.main.bundleIdentifier { return true }
        }
        return app.url.resolvingSymlinksInPath().path == Bundle.main.bundleURL.resolvingSymlinksInPath().path
    }

    // MARK: Finding leftovers

    private struct Location {
        let relPath: String
        let category: String
        let nameMatch: Bool        // folders here may be named after the app
        let crashReports: Bool
        let groupContainers: Bool
        init(_ relPath: String, _ category: String, nameMatch: Bool = false,
             crashReports: Bool = false, groupContainers: Bool = false) {
            self.relPath = relPath; self.category = category; self.nameMatch = nameMatch
            self.crashReports = crashReports; self.groupContainers = groupContainers
        }
    }

    private static let locations: [Location] = [
        Location("Library/Application Support", "Application Support", nameMatch: true),
        Location("Library/Caches", "Caches", nameMatch: true),
        Location("Library/Preferences", "Preferences"),
        Location("Library/Preferences/ByHost", "Preferences"),
        Location("Library/Containers", "Container"),
        Location("Library/Group Containers", "Group Container", groupContainers: true),
        Location("Library/Saved Application State", "Saved State"),
        Location("Library/HTTPStorages", "Web Data"),
        Location("Library/WebKit", "Web Data"),
        Location("Library/Cookies", "Cookies"),
        Location("Library/Application Scripts", "Scripts"),
        Location("Library/LaunchAgents", "Launch Agent"),
        Location("Library/Logs", "Logs", nameMatch: true),
        Location("Library/Logs/DiagnosticReports", "Crash Reports", crashReports: true),
    ]

    /// Suffixes macOS appends to a bundle id for per-app files.
    private static let bundleSuffixes = ["", ".plist", ".savedstate", ".binarycookies"]

    /// - Parameter installed: every installed app, so that items belonging to
    ///   another app whose bundle id merely *starts with* this one's
    ///   (`com.google.Chrome.app.…` vs `com.google.Chrome`) are left alone.
    static func leftovers(for app: InstalledApp, installed: [InstalledApp] = []) -> [Leftover] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let bid = app.bundleId?.lowercased()
        let otherIds = installed.compactMap { $0.bundleId?.lowercased() }
            .filter { $0 != bid && bid.map($0.hasPrefix) == true }
        func belongsToOtherApp(_ n: String) -> Bool {
            otherIds.contains { n == $0 || n.hasPrefix($0 + ".") }
        }
        // Short or generic names ("App", "Go") would match unrelated folders.
        let names = Set([app.name, app.url.deletingPathExtension().lastPathComponent]
            .map { $0.lowercased() }
            .filter { $0.count >= 4 })

        // Vendor folders: "Application Support/Google/Chrome" for com.google.Chrome
        // ("Google Chrome"). Only the app's own subfolder is taken, never the
        // vendor folder that other apps of the same company share.
        let vendor: String? = bid.flatMap { b in
            let parts = b.split(separator: ".")
            return parts.count >= 3 ? String(parts[1]) : nil
        }
        var vendorChildNames = names
        if let vendor {
            for n in names where n.hasPrefix(vendor + " ") {
                let rest = String(n.dropFirst(vendor.count + 1))
                if rest.count >= 4 { vendorChildNames.insert(rest) }
            }
        }

        var found: [URL: (String, Leftover.Match)] = [:]

        for loc in locations {
            let dir = home.appendingPathComponent(loc.relPath)
            guard let entries = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for entry in entries {
                let n = entry.lowercased()
                var match: Leftover.Match?

                if let bid {
                    if bundleSuffixes.contains(where: { n == bid + $0 }) {
                        match = .bundleId
                    } else if loc.groupContainers,
                              n.hasSuffix("." + bid) || n == "group." + bid {
                        // "<TEAMID>.com.vendor.app" or "group.com.vendor.app"
                        match = .bundleId
                    } else if n.hasPrefix(bid + "."), !belongsToOtherApp(n) {
                        // Helpers and per-host files: "com.vendor.app.ShipIt",
                        // "com.vendor.app.<host-uuid>.plist"
                        match = .bundleId
                    }
                }
                if match == nil, loc.nameMatch, names.contains(n) {
                    match = .appName
                }
                if match == nil, loc.nameMatch, let vendor, n == vendor,
                   let subs = try? fm.contentsOfDirectory(atPath: dir.appendingPathComponent(entry).path) {
                    for s in subs where vendorChildNames.contains(s.lowercased()) {
                        let url = dir.appendingPathComponent(entry).appendingPathComponent(s)
                        if found[url] == nil { found[url] = (loc.category, .appName) }
                    }
                }
                if match == nil, loc.crashReports,
                   names.contains(where: { n.hasPrefix($0 + "-") || n.hasPrefix($0 + "_") }),
                   n.hasSuffix(".ips") || n.hasSuffix(".crash") || n.hasSuffix(".diag") {
                    match = .appName
                }

                if let match {
                    let url = dir.appendingPathComponent(entry)
                    if found[url] == nil { found[url] = (loc.category, match) }
                }
            }
        }

        return found.map { url, info in
            Leftover(url: url, category: info.0, size: itemSize(url), match: info.1)
        }
        .sorted { $0.size > $1.size }
    }

    /// Allocated size of a file, or the recursive total of a folder.
    static func itemSize(_ url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        guard let rv = try? url.resourceValues(forKeys: keys) else { return 0 }
        if rv.isSymbolicLink == true { return 0 }
        if rv.isDirectory != true { return Int64(rv.totalFileAllocatedSize ?? 0) }
        guard let e = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: Array(keys), options: [],
            errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        var done = false
        while !done {
            autoreleasepool {
                for _ in 0..<2_000 {
                    guard let f = e.nextObject() as? URL else { done = true; return }
                    guard let v = try? f.resourceValues(forKeys: keys), v.isRegularFile == true else { continue }
                    total += Int64(v.totalFileAllocatedSize ?? 0)
                }
            }
        }
        return total
    }

    // MARK: Removing

    static func runningInstances(of app: InstalledApp) -> [NSRunningApplication] {
        let path = app.url.resolvingSymlinksInPath().path
        return NSWorkspace.shared.runningApplications.filter { running in
            if let bid = app.bundleId, running.bundleIdentifier == bid { return true }
            return running.bundleURL?.resolvingSymlinksInPath().path == path
        }
    }

    /// Asks the app to quit, then force-quits whatever is still running after
    /// `timeout` seconds. Returns true once nothing is left running.
    static func quit(_ app: InstalledApp, timeout: TimeInterval = 6) async -> Bool {
        let running = await MainActor.run { runningInstances(of: app) }
        guard !running.isEmpty else { return true }
        await MainActor.run { running.forEach { _ = $0.terminate() } }

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await MainActor.run(body: { running.allSatisfy(\.isTerminated) }) { return true }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        await MainActor.run { running.filter { !$0.isTerminated }.forEach { _ = $0.forceTerminate() } }
        try? await Task.sleep(nanoseconds: 800_000_000)
        return await MainActor.run { running.allSatisfy(\.isTerminated) }
    }

    struct TrashResult {
        var trashed: [URL] = []
        var failed: [(url: URL, reason: String)] = []
    }

    /// Moves each item to the Trash. Items that need admin rights (some App
    /// Store apps are owned by root) are reported as failed so the user can
    /// drag them to the Trash in Finder, which asks for the password.
    static func moveToTrash(_ urls: [URL]) -> TrashResult {
        var result = TrashResult()
        let fm = FileManager.default
        for url in urls {
            guard fm.fileExists(atPath: url.path) else { continue }
            do {
                try fm.trashItem(at: url, resultingItemURL: nil)
                result.trashed.append(url)
            } catch {
                result.failed.append((url, (error as NSError).localizedDescription))
            }
        }
        return result
    }
}
