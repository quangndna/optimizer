import AppKit
import SwiftUI

/// The Uninstall window: pick an app on the left, review everything that will
/// be removed on the right (the bundle plus its ~/Library leftovers), then move
/// it all to the Trash in one go.
struct UninstallView: View {
    @ObservedObject var model: UninstallModel
    @ObservedObject var themeStore: ThemeStore
    var embedded = false
    private var theme: Theme { themeStore.theme }

    var body: some View {
        HStack(spacing: 0) {
            appList
                .frame(width: 280)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, embedded ? 0 : 28)   // clear the transparent title bar
        .modifier(StandaloneChrome(enabled: !embedded, theme: theme, minWidth: 760, minHeight: 520))
    }

    // MARK: App list

    private var appList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Applications")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                Spacer()
                if model.loadingApps {
                    ProgressView().controlSize(.small)
                } else {
                    Button { model.loadApps() } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.borderless)
                    .help("Reload the list")
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                TextField("Search apps", text: $model.search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(0.06)))
            .padding(.horizontal, 14)
            .padding(.top, 10)

            Picker("", selection: $model.sortBySize) {
                Text("Name").tag(false)
                Text("Size").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(model.visibleApps) { app in
                        AppRow(app: app, selected: model.selected?.id == app.id) {
                            model.select(app)
                        }
                    }
                    if !model.loadingApps && model.visibleApps.isEmpty {
                        Text(model.search.isEmpty ? "No removable apps found." : "No matches.")
                            .font(.system(size: 12)).foregroundStyle(.tertiary)
                            .padding(.vertical, 16)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
        }
        .background(.primary.opacity(0.025))
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        if let app = model.selected {
            VStack(alignment: .leading, spacing: 0) {
                header(app)
                Divider()
                if model.scanningLeftovers {
                    VStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Looking for leftover files…")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            if let outcome = model.outcome { OutcomeBanner(outcome: outcome, onReveal: model.reveal) }
                            if model.items.isEmpty {
                                Text("Nothing left to remove.")
                                    .font(.system(size: 12)).foregroundStyle(.tertiary)
                                    .padding(.vertical, 12)
                            }
                            ForEach(model.items) { item in
                                ItemRow(item: item, checked: model.checked.contains(item.id),
                                        onToggle: { model.toggle(item) },
                                        onReveal: { model.reveal(item.url) })
                            }
                            if model.items.contains(where: \.byName) {
                                Text("Items marked “by name” match the app’s name rather than its identifier — check them before removing.")
                                    .font(.system(size: 10)).foregroundStyle(.secondary)
                                    .padding(.top, 8)
                            }
                        }
                        .padding(16)
                    }
                    Divider()
                    actionBar
                }
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "xmark.bin")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.tertiary)
                Text("Select an app to see everything it installed.")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                Text("Optimizer finds its caches, preferences, containers and other leftovers in your Library, and moves them all to the Trash together.")
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
                Button("Grant Full Disk Access for complete results") { model.openFullDiskAccessSettings() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11, weight: .medium))
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func header(_ app: InstalledApp) -> some View {
        HStack(spacing: 14) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable().frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.system(size: 17, weight: .bold, design: .rounded))
                Text([app.version.map { "Version \($0)" }, app.bundleId].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                if !model.scanningLeftovers {
                    let leftovers = model.items.filter { !$0.isBundle }.count
                    Text(leftovers == 0
                         ? "No leftovers found"
                         : "\(leftovers) leftover item\(leftovers == 1 ? "" : "s") · \(Fmt.bytes(UInt64(max(0, model.leftoverSize))))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(16)
    }

    private var actionBar: some View {
        let count = model.checked.count
        let removesBundle = model.items.contains { $0.isBundle && model.checked.contains($0.id) }
        return HStack {
            Text(count == 0 ? "Nothing selected"
                 : "\(count) selected · \(Fmt.bytes(UInt64(max(0, model.checkedSize))))")
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Spacer()
            if model.removing {
                ProgressView().controlSize(.small)
            }
            Button {
                model.uninstall()
            } label: {
                Text(removesBundle ? "Uninstall" : "Remove Leftovers")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 6)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(count == 0 || model.removing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

// MARK: - Rows

private struct AppRow: View {
    let app: InstalledApp
    let selected: Bool
    var onSelect: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            Image(nsImage: IconLoader.icon(for: app.url.path))
                .resizable().frame(width: 22, height: 22)
            Text(app.name)
                .font(.system(size: 12.5))
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 6)
            if app.size > 0 {
                Text(Fmt.bytes(UInt64(app.size)))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.22)
                      : hovering ? Color.primary.opacity(0.05) : .clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onSelect)
    }
}

private struct ItemRow: View {
    let item: UninstallModel.Item
    let checked: Bool
    var onToggle: () -> Void
    var onReveal: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { checked }, set: { _ in onToggle() }))
                .toggleStyle(.checkbox)
                .labelsHidden()

            Image(nsImage: IconLoader.icon(for: item.url.path))
                .resizable().frame(width: 18, height: 18)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: item.isBundle ? .semibold : .regular))
                        .lineLimit(1).truncationMode(.middle)
                    if item.byName {
                        Text("by name")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(.orange.opacity(0.18)))
                            .foregroundStyle(.orange)
                    }
                }
                Text("\(item.category) · \(abbreviated(item.url.deletingLastPathComponent().path))")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }

            Spacer(minLength: 8)

            Text(Fmt.bytes(UInt64(max(0, item.size))))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .frame(width: 70, alignment: .trailing)

            Button(action: onReveal) {
                Image(systemName: "arrow.up.forward.app").font(.system(size: 11))
            }
            .buttonStyle(.borderless)
            .opacity(hovering ? 1 : 0)
            .help("Reveal in Finder")
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(hovering ? Color.primary.opacity(0.05) : Color.primary.opacity(0.02))
        )
        .onHover { hovering = $0 }
    }

    private func abbreviated(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}

private struct OutcomeBanner: View {
    let outcome: UninstallModel.Outcome
    var onReveal: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if outcome.trashedCount > 0 {
                Label("Moved \(outcome.trashedCount) item\(outcome.trashedCount == 1 ? "" : "s") to the Trash · \(Fmt.bytes(UInt64(max(0, outcome.freed)))) freed once you empty it",
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            if outcome.quitFailed {
                Label("\(outcome.appName) didn’t quit, so nothing was removed. Quit it and try again.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else if !outcome.failed.isEmpty {
                Label("\(outcome.failed.count) item\(outcome.failed.count == 1 ? "" : "s") couldn’t be moved (it may need your password). Drag it to the Trash in Finder:",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                ForEach(outcome.failed, id: \.url) { f in
                    Button(f.url.lastPathComponent) { onReveal(f.url) }
                        .buttonStyle(.link)
                        .padding(.leading, 22)
                }
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.04)))
        .padding(.bottom, 8)
    }
}
