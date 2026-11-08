import AppKit
import SwiftUI

struct ContentView: View {
    @Environment(GhosttyAppManager.self) var ghosttyManager
    @Environment(FileExplorerStore.self) var fileExplorerStore
    @Environment(ProjectStore.self) var projectStore
    @Environment(RightDockStore.self) var rightDockStore
    @Environment(TerminalWorkspaceStore.self) var workspaceStore

    @AppStorage(SpaceSidebar.visibleKey) private var isSidebarVisible = true
    @AppStorage(SpaceSidebar.widthKey) private var sidebarWidth = Double(AppSpacing.sidebarWidth)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let leftChrome = isSidebarVisible ? SpaceSidebar.clampedWidth(sidebarWidth) : 0
            let hostWidth = max(0, geo.size.width - leftChrome)

            HStack(spacing: 0) {
                if isSidebarVisible {
                    SpaceSidebar(
                        width: $sidebarWidth,
                        onQuickOpen: { fileExplorerStore.presentQuickOpen(projectURL: quickOpenSearchRoot) },
                        onHide: { isSidebarVisible = false }
                    )
                    .transition(AppMotion.transition(.move(edge: .leading), reduceMotion: reduceMotion))
                }

                VStack(spacing: 0) {
                    mainTopBar

                    // Center + right dock
                    HStack(spacing: 0) {
                        terminalContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .frame(width: rightDockStore.isFullscreen ? 0 : nil)
                            .clipped()

                        softVerticalDivider
                            .frame(width: rightDockStore.isExpanded ? 1 : 0)
                            .opacity(rightDockStore.isExpanded ? 1 : 0)

                        RightDockView(hostWidth: hostWidth)
                            .frame(
                                width: rightDockStore.isExpanded
                                    ? rightDockStore.effectiveWidth(hostWidth: hostWidth)
                                    : 0
                            )
                            .frame(maxHeight: .infinity)
                            .opacity(rightDockStore.isExpanded ? 1 : 0)
                            .disabled(!rightDockStore.isExpanded)
                            .allowsHitTesting(rightDockStore.isExpanded)
                            .accessibilityHidden(!rightDockStore.isExpanded)
                            .clipped()

                        if !rightDockStore.isExpanded {
                            RightDockRail()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .animation(AppMotion.sidebar.animation(reduceMotion: reduceMotion), value: isSidebarVisible)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                StatusBarView()
            }
            .background(AppPalette.base)
        }
        // Hidden title bar: the sidebar header / top bar run under the
        // traffic lights.
        .ignoresSafeArea(.container, edges: .top)
        .background(TrafficLightsPositioner())
        .navigationTitle("")
        .background {
            Button("") { fileExplorerStore.presentQuickOpen(projectURL: quickOpenSearchRoot) }
                .keyboardShortcut("p", modifiers: [.command])
                .hidden()
        }
        .overlay {
            if fileExplorerStore.isQuickOpenPresented {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.001)
                        .onTapGesture { fileExplorerStore.dismissQuickOpen() }

                    QuickOpenPanel()
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                .zIndex(100)
            }
        }
        .animation(.easeOut(duration: 0.15), value: fileExplorerStore.isQuickOpenPresented)
        .onReceive(NotificationCenter.default.publisher(for: .quickOpen)) { _ in
            fileExplorerStore.presentQuickOpen(projectURL: quickOpenSearchRoot)
        }
        .onChange(of: fileExplorerStore.isQuickOpenPresented) { _, presented in
            guard !presented else { return }
            // Hand the keyboard back after the panel closes, otherwise the
            // window is left with no first responder and keys go nowhere.
            guard !rightDockStore.isFullscreen else { return }
            if let paneID = workspaceStore.activeFocusedPaneID {
                _ = ghosttyManager.focusPane(paneID)
            }
        }
        .onChange(of: rightDockStore.activeTab) { _, _ in
            resignFirstResponderForTabSwitch()
        }
        .onChange(of: rightDockStore.isExpanded) { _, newValue in
            AppLogger.log("resize", "RightDock.isExpanded -> %@ activeTab=%@",
                          newValue ? "TRUE" : "FALSE", rightDockStore.activeTab.rawValue)
            resignFirstResponderForTabSwitch()
        }
        .onChange(of: rightDockStore.isFullscreen) { _, newValue in
            AppLogger.log("resize", "RightDock.isFullscreen -> %@ activeTab=%@",
                          newValue ? "TRUE" : "FALSE", rightDockStore.activeTab.rawValue)
        }
    }

    /// Directory Quick Open should search. Mirrors `syncActiveProjectContext`:
    /// projects use their fixed URL, free terminals follow the focused pane's
    /// shell cwd. Without this, ⌘P in a free terminal could still answer with
    /// the previously opened project's files.
    private var quickOpenSearchRoot: URL? {
        switch projectStore.activeKind {
        case .project:
            return projectStore.activeProjectURL
        case .freeTerminal:
            // No $HOME fallback: an un-scanned pane should leave the panel
            // empty rather than kick off a recursive scan of the home folder.
            return workspaceStore.activePaneWorkingDirectory
        case .none:
            return nil
        }
    }

    /// Top row of the main column: drags the window, and while the sidebar is
    /// hidden leaves room for the traffic lights and offers "show sidebar".
    private var mainTopBar: some View {
        HStack(spacing: 0) {
            if !isSidebarVisible {
                SidebarIconButton(systemImage: "sidebar.left", help: "Show Sidebar (⌃⌘S)") {
                    isSidebarVisible = true
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, isSidebarVisible ? 10 : WindowChrome.trafficLightsInset)
        .frame(height: WindowChrome.topRowHeight)
        .background {
            ZStack {
                AppPalette.windowBase
                WindowDragArea()
            }
        }
    }

    private var softVerticalDivider: some View {
        Rectangle()
            .fill(AppPalette.border)
            .frame(width: 1)
            .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    private var terminalContent: some View {
        if ghosttyManager.isReady {
            TerminalWorkspaceView(
                ghosttyApp: ghosttyManager.app!,
                isVisible: !rightDockStore.isFullscreen
            )
        } else if let error = ghosttyManager.error {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("Terminal initialization failed")
                    .font(.headline)
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView("Initializing terminal...")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @MainActor
    private func resignFirstResponderForTabSwitch() {
        guard let window = NSApp.keyWindow else { return }
        window.endEditing(for: nil)
        window.makeFirstResponder(nil)
    }
}
