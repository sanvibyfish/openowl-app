import AppKit
import SwiftUI

struct ContentView: View {
    @Environment(GhosttyAppManager.self) var ghosttyManager
    @Environment(FileExplorerStore.self) var fileExplorerStore
    @Environment(ProjectStore.self) var projectStore
    @Environment(InspectorStore.self) var inspector
    @Environment(TerminalWorkspaceStore.self) var workspaceStore
    @Environment(EditorStore.self) var editorStore
    @Environment(CommandPaletteStore.self) var commandPalette

    @AppStorage(SpaceSidebar.visibleKey) private var isSidebarVisible = true
    @AppStorage(SpaceSidebar.widthKey) private var sidebarWidth = Double(AppSpacing.sidebarWidth)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let leftChrome = isSidebarVisible ? SpaceSidebar.clampedWidth(sidebarWidth) : 0
            // Width the card and the inspector share inside the side gutters.
            let hostWidth = max(0, geo.size.width - leftChrome - 2 * AppSpacing.cardGutter)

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
                    TabStrip(showsSidebarButton: !isSidebarVisible) {
                        isSidebarVisible = true
                    }

                    // Card + inspector. The inspector stays mounted at width 0
                    // while collapsed so its views keep their state.
                    HStack(spacing: 0) {
                        MainCard {
                            terminalContent
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        InspectorPanel(hostWidth: hostWidth)
                            .frame(
                                width: inspector.isExpanded
                                    ? inspector.effectiveWidth(hostWidth: hostWidth)
                                    : 0
                            )
                            .frame(maxHeight: .infinity)
                            .padding(.leading, inspector.isExpanded ? AppSpacing.cardGutter : 0)
                            .opacity(inspector.isExpanded ? 1 : 0)
                            .disabled(!inspector.isExpanded)
                            .allowsHitTesting(inspector.isExpanded)
                            .accessibilityHidden(!inspector.isExpanded)
                    }
                    .padding(.horizontal, AppSpacing.cardGutter)
                    .padding(.bottom, AppSpacing.cardGutter)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .animation(AppMotion.inspector.animation(reduceMotion: reduceMotion), value: inspector.isExpanded)
                }
            }
            .animation(AppMotion.sidebar.animation(reduceMotion: reduceMotion), value: isSidebarVisible)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                StatusBarView()
            }
            .background(AppPalette.windowBase)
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
        .overlay(alignment: .top) {
            // Backdrop and panel are separate children so the panel's own
            // transition runs: 140ms in (y −4 → 0, scale .98 → 1, fade),
            // 100ms fade out; a plain fade under Reduce Motion.
            ZStack(alignment: .top) {
                if commandPalette.isPresented {
                    Color.black.opacity(0.001)
                        .onTapGesture { commandPalette.dismiss() }

                    CommandPalettePanel()
                        .padding(.top, 112)
                        .padding(.horizontal, 24)
                        .transition(.asymmetric(
                            insertion: AppMotion.transition(
                                .offset(y: -4).combined(with: .scale(scale: 0.98, anchor: .top)).combined(with: .opacity),
                                reduceMotion: reduceMotion
                            ),
                            removal: .opacity
                        ))
                }
            }
            .animation(
                (commandPalette.isPresented ? AppMotion.paletteIn : AppMotion.paletteOut)
                    .animation(reduceMotion: reduceMotion),
                value: commandPalette.isPresented
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: .quickOpen)) { _ in
            fileExplorerStore.presentQuickOpen(projectURL: quickOpenSearchRoot)
        }
        .onChange(of: fileExplorerStore.isQuickOpenPresented) { _, presented in
            guard !presented else { return }
            // Hand the keyboard back after the panel closes, otherwise the
            // window is left with no first responder and keys go nowhere.
            guard editorStore.front == .terminal else { return }
            if let paneID = workspaceStore.activeFocusedPaneID {
                _ = ghosttyManager.focusPane(paneID)
            }
        }
        .onChange(of: inspector.activeTab) { _, _ in
            resignFirstResponderForTabSwitch()
        }
        .onChange(of: inspector.isExpanded) { _, newValue in
            AppLogger.log("resize", "Inspector.isExpanded -> %@ activeTab=%@",
                          newValue ? "TRUE" : "FALSE", inspector.activeTab.rawValue)
            resignFirstResponderForTabSwitch()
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

    @ViewBuilder
    private var terminalContent: some View {
        if ghosttyManager.isReady {
            TerminalWorkspaceView(
                ghosttyApp: ghosttyManager.app!,
                isVisible: editorStore.front == .terminal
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
