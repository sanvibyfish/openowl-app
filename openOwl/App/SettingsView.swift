import SwiftUI

// MARK: - Appearance Preference

enum AppAppearance: String, CaseIterable, Identifiable {
    case system = "system"
    case light  = "light"
    case dark   = "dark"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "System"
        case .light:  return "Light"
        case .dark:   return "Dark"
        }
    }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light:  return "sun.max"
        case .dark:   return "moon"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light:  return NSAppearance(named: .aqua)
        case .dark:   return NSAppearance(named: .darkAqua)
        }
    }

    static var current: AppAppearance {
        guard let raw = UserDefaults.standard.string(forKey: "openowl.appearance"),
              let value = AppAppearance(rawValue: raw) else { return .system }
        return value
    }

    static func apply(_ appearance: AppAppearance) {
        if appearance == .system {
            UserDefaults.standard.removeObject(forKey: "openowl.appearance")
        } else {
            UserDefaults.standard.set(appearance.rawValue, forKey: "openowl.appearance")
        }
        NSApp.appearance = appearance.nsAppearance
    }
}

// MARK: - Notification Sound

// MARK: - Settings View

enum SettingsSection: String, CaseIterable, Identifiable {
    case appearance
    case terminal
    case remoteAccess

    /// The page Settings shows. The sidebar's "Remote access" row writes it
    /// before opening the window, so it lands on that page.
    static let storageKey = "openowl.settings.section"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance:   return "Appearance"
        case .terminal:     return "Terminal"
        case .remoteAccess: return "Remote access"
        }
    }

    var icon: String {
        switch self {
        case .appearance:   return "circle.lefthalf.filled"
        case .terminal:     return "terminal"
        case .remoteAccess: return "iphone"
        }
    }
}

struct SettingsView: View {
    @AppStorage(SettingsSection.storageKey) private var section: SettingsSection = .appearance

    /// Remote access is hidden while `RemoteAccess.isEnabled` is off, even if
    /// an earlier build left it as the stored page.
    private var shownSection: SettingsSection {
        section == .remoteAccess && !RemoteAccess.isEnabled ? .appearance : section
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SettingsSection.allCases.filter { $0 != .remoteAccess || RemoteAccess.isEnabled }) { item in
                    Button {
                        section = item
                    } label: {
                        Label(item.title, systemImage: item.icon)
                            .font(.system(size: 13))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(shownSection == item ? AppPalette.selected : .clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(10)
            .frame(width: 200)

            Divider()

            Group {
                switch shownSection {
                case .appearance:   AppearanceSettingsPage()
                case .terminal:     TerminalSettingsPage()
                case .remoteAccess: RemoteAccessSettingsPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 720, height: 540)
    }
}

private struct AppearanceSettingsPage: View {
    @State private var appearance: AppAppearance = .current

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Window Mode", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { option in
                        Label(option.label, systemImage: option.icon)
                            .tag(option)
                    }
                }
                .pickerStyle(.inline)
                .onChange(of: appearance) { _, newValue in
                    AppAppearance.apply(newValue)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct TerminalSettingsPage: View {
    @State private var terminalTheme: String = GhosttyConfig.readOverride(key: "theme") ?? ""
    @State private var themeSearchQuery = ""
    @State private var showRestartHint = false

    private var availableThemes: [String] {
        let themes = Self.loadThemeList()
        if themeSearchQuery.isEmpty { return themes }
        return themes.filter { $0.localizedCaseInsensitiveContains(themeSearchQuery) }
    }

    var body: some View {
        Form {
            Section("Terminal Theme") {
                TextField("Search themes...", text: $themeSearchQuery)
                    .textFieldStyle(.roundedBorder)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(availableThemes, id: \.self) { theme in
                            Button {
                                terminalTheme = theme
                            } label: {
                                Text(theme)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(terminalTheme == theme ? Color.accentColor : Color.clear)
                                    .foregroundStyle(terminalTheme == theme ? .white : .primary)
                                    .cornerRadius(4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(4)
                }
                .frame(height: 200)
                .background(AppPalette.surface)
                .cornerRadius(6)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 0.5)
                )
                .onChange(of: terminalTheme) { _, newValue in
                    guard !newValue.isEmpty else { return }
                    GhosttyConfig.setOverride(key: "theme", value: newValue)
                    showRestartHint = true
                }

                if showRestartHint {
                    Label("Restart app to apply theme change", systemImage: "arrow.clockwise")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private static func loadThemeList() -> [String] {
        // Find themes directory in ghostty resources
        guard let resourcesDir = ProcessInfo.processInfo.environment["GHOSTTY_RESOURCES_DIR"] else {
            return []
        }
        let themesDir = URL(fileURLWithPath: resourcesDir).appendingPathComponent("themes")
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: themesDir,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        ) else { return [] }

        return files
            .map { $0.lastPathComponent }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}

// MARK: - Remote access

private struct RemoteAccessSettingsPage: View {
    @Environment(RemoteTakeoverLog.self) private var takeovers
    @AppStorage(RemoteControlServer.pinDesktopSizeKey) private var pinDesktopSize = false
    @State private var readiness: RemoteAccessReadiness.Snapshot?

    private static let sharingSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.Sharing-Settings.extension"
    )!

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Remote access")
                        .font(.system(size: 20, weight: .semibold))
                    Text("Continue any pane from your phone or another computer. You connect to this Mac with SSH, then run openowl. openOwl itself never opens a port.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                readinessCard

                section("Connect from your phone") {
                    if let readiness, let host = readiness.sshHost {
                        ForEach(RemoteAccessReadiness.connectCommands(user: readiness.user, host: host), id: \.self) { command in
                            CopyableCommandRow(command: command)
                        }
                    }
                    Text("You land in the pane you were using here. Ctrl-A s switches session, Ctrl-A d leaves — the pane keeps running.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                section("While a pane is attached") {
                    Toggle(isOn: $pinDesktopSize) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Pin desktop size")
                                .font(.system(size: 13))
                            Text("Keep this Mac's pane size. The remote screen shows the desktop layout instead of reflowing to fit, and the pane is only viewed. Applies to the next attach.")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .toggleStyle(.switch)
                }

                section("Recent takeovers") {
                    if takeovers.entries.isEmpty {
                        Text("No remote takeovers since openOwl started.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(takeovers.entries) { entry in
                                RecentTakeoverRow(entry: entry)
                                if entry.id != takeovers.entries.last?.id {
                                    Divider()
                                }
                            }
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { await refreshReadiness() }
        // Coming back from System Settings is the moment Remote Login changes.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshReadiness() }
        }
    }

    private func refreshReadiness() async {
        readiness = await Task.detached { RemoteAccessReadiness.probe() }.value
    }

    private var readinessCard: some View {
        VStack(spacing: 0) {
            if let readiness {
                cliRow(readiness.cli)
                Divider()
                ReadinessRow(
                    isReady: readiness.remoteLoginOn,
                    title: "Remote Login (SSH)",
                    detail: readiness.remoteLoginOn
                        ? "On — this Mac accepts SSH connections."
                        : "Off — turn on Remote Login in General › Sharing."
                ) {
                    if !readiness.remoteLoginOn {
                        Button("Open System Settings") {
                            NSWorkspace.shared.open(Self.sharingSettingsURL)
                        }
                    }
                }
                Divider()
                ReadinessRow(
                    isReady: readiness.tailscale.address != nil,
                    title: "Reachable away from home",
                    detail: reachabilityDetail(readiness)
                ) { EmptyView() }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .padding(16)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(AppPalette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(AppPalette.border, lineWidth: 1)
        )
    }

    private func cliRow(_ status: RemoteAccessReadiness.CLIStatus) -> some View {
        let path = "~/.local/bin/openowl"
        let detail: String
        let isReady: Bool
        switch status {
        case .installed(let target):
            isReady = true
            detail = "\(path) → \(target)"
        case .broken(let target):
            isReady = false
            detail = "\(path) points to \(target), which is gone. Run ./scripts/install-cli.sh in the openOwl repo again."
        case .missing:
            isReady = false
            detail = "Not found at \(path). Run ./scripts/install-cli.sh in the openOwl repo."
        }
        return ReadinessRow(isReady: isReady, title: "openowl command installed", detail: detail) { EmptyView() }
    }

    private func reachabilityDetail(_ readiness: RemoteAccessReadiness.Snapshot) -> String {
        let lan = readiness.lanIPv4.map { "LAN \($0)" } ?? "No LAN address"
        switch readiness.tailscale {
        case .connected(let address):
            return "Tailscale \(address) · \(lan)"
        case .notConnected:
            return "Tailscale is installed but not connected · \(lan)"
        case .notInstalled:
            return "\(lan) only. Install Tailscale to connect from outside this network."
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            content()
        }
    }
}

private struct ReadinessRow<Action: View>: View {
    let isReady: Bool
    let title: String
    let detail: String
    @ViewBuilder let action: () -> Action

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: isReady ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 14))
                .foregroundStyle(isReady ? Color.green : Color.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            action()
        }
        .padding(12)
    }
}

private struct CopyableCommandRow: View {
    let command: String

    var body: some View {
        HStack(spacing: 8) {
            Text(command)
                .font(.system(size: 13, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(AppPalette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(AppPalette.border, lineWidth: 1)
        )
    }
}

private struct RecentTakeoverRow: View {
    let entry: RemoteTakeover

    var body: some View {
        HStack(spacing: 10) {
            Text(entry.spaceName.isEmpty ? entry.paneTitle : "\(entry.paneTitle) · \(entry.spaceName)")
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(entry.state == .attached ? "Attached" : "Left")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(entry.state == .attached ? AppPalette.remote : Color.secondary)
            Text(entry.pinned ? "\(entry.cols)×\(entry.rows) pinned" : "\(entry.cols)×\(entry.rows)")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
            Text(entry.date, style: .time)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 7)
    }
}
