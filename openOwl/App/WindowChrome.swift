import AppKit
import SwiftUI

/// Hidden-title-bar chrome (REQ-011). The window uses `.windowStyle(.hiddenTitleBar)`
/// and the content runs under the title bar; this file centres the traffic
/// lights in the 48pt top row and makes the empty parts of that row drag the
/// window.
enum WindowChrome {
    /// Height of the top row (sidebar header / main column top bar).
    static let topRowHeight: CGFloat = AppSpacing.tabRowHeight
    /// Horizontal room the traffic lights take at the leading edge of the top row.
    static let trafficLightsInset: CGFloat = 78
}

/// Centres the traffic lights vertically in the top row. AppKit lays the title
/// bar out again on resize and when leaving full screen, so it is re-applied
/// then (the same hooks Electron's `trafficLightPosition` uses).
struct TrafficLightsPositioner: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { PositionerView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class PositionerView: NSView {
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers = []
            guard let window else { return }
            for name in [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification] {
                observers.append(NotificationCenter.default.addObserver(
                    forName: name, object: window, queue: .main
                ) { [weak window] _ in
                    MainActor.assumeIsolated {
                        if let window { Self.position(in: window) }
                    }
                })
            }
            Self.position(in: window)
        }

        static func position(in window: NSWindow) {
            guard !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton),
                  let titlebarContainer = close.superview?.superview else { return }
            let height = WindowChrome.topRowHeight
            var frame = titlebarContainer.frame
            frame.size.height = height
            frame.origin.y = window.frame.height - height
            titlebarContainer.frame = frame

            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window.standardWindowButton(kind) else { continue }
                button.setFrameOrigin(NSPoint(
                    x: button.frame.origin.x,
                    y: ((height - button.frame.height) / 2).rounded()
                ))
            }
        }
    }
}

/// Empty top-row space that drags the window, and zooms / minimizes on
/// double-click per the system "double-click a window's title bar" setting.
/// The title bar itself no longer gets these clicks: the content sits on top.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
                case "Minimize": window.performMiniaturize(nil)
                case "None": break
                default: window.performZoom(nil)
                }
                return
            }
            window.performDrag(with: event)
        }
    }
}
