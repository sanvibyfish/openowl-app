import AppKit
import SwiftUI
import Testing
@testable import openOwl

@Suite("Terminal fallback responder policy")
@MainActor
struct TerminalKeyboardRoutingTests {
    @Test func hostingContainerAllowsFallback() {
        let window = NSWindow()
        let hostingView = NSHostingView(rootView: EmptyView())
        window.contentView = hostingView

        #expect(TerminalFallbackResponderPolicy.allowsFallback(
            from: hostingView,
            in: window,
            terminalWindow: window
        ))
    }

    @Test func noninteractiveHostingSubviewAllowsFallback() {
        let window = NSWindow()
        let hostingView = NSHostingView(rootView: EmptyView())
        let subtreeView = NSView()
        hostingView.addSubview(subtreeView)
        window.contentView = hostingView

        #expect(TerminalFallbackResponderPolicy.allowsFallback(
            from: subtreeView,
            in: window,
            terminalWindow: window
        ))
    }

    @Test func textInputInsideHostingSubviewBlocksFallback() {
        let window = NSWindow()
        let hostingView = NSHostingView(rootView: EmptyView())
        let subtreeView = NSView()
        let field = NSTextField()
        hostingView.addSubview(subtreeView)
        subtreeView.addSubview(field)
        window.contentView = hostingView

        #expect(!TerminalFallbackResponderPolicy.allowsFallback(
            from: field,
            in: window,
            terminalWindow: window
        ))
    }

    @Test func windowAllowsFallback() {
        let window = NSWindow()
        window.makeFirstResponder(window)

        #expect(TerminalFallbackResponderPolicy.allowsFallback(
            from: window.firstResponder,
            in: window,
            terminalWindow: window
        ))
    }

    @Test func attachedTextFieldAndTextViewBlockFallback() {
        let window = NSWindow()
        let container = NSView()
        let field = NSTextField()
        let editor = NSTextView()
        container.addSubview(field)
        container.addSubview(editor)
        window.contentView = container
        window.makeFirstResponder(field)
        #expect(!TerminalFallbackResponderPolicy.allowsFallback(
            from: window.firstResponder,
            in: window,
            terminalWindow: window
        ))
        #expect(!TerminalFallbackResponderPolicy.allowsFallback(
            from: editor,
            in: window,
            terminalWindow: window
        ))
    }

    @Test func detachedOrHiddenTextInputAllowsFallback() {
        let window = NSWindow()
        let container = NSView()
        let hiddenField = NSTextField()
        hiddenField.isHidden = true
        container.addSubview(hiddenField)
        window.contentView = container

        #expect(TerminalFallbackResponderPolicy.allowsFallback(
            from: hiddenField,
            in: window,
            terminalWindow: window
        ))
        #expect(TerminalFallbackResponderPolicy.allowsFallback(
            from: NSTextField(),
            in: window,
            terminalWindow: window
        ))
    }

    @Test func interactiveDescendantOfOutlineBlocksFallback() {
        let window = NSWindow()
        let outline = NSOutlineView()
        let internalView = NSView()
        outline.addSubview(internalView)
        window.contentView = outline

        #expect(!TerminalFallbackResponderPolicy.allowsFallback(
            from: internalView,
            in: window,
            terminalWindow: window
        ))
    }

    @Test func commandButtonsAllowFallback() {
        let window = NSWindow()
        let button = NSButton()
        window.contentView = button

        #expect(TerminalFallbackResponderPolicy.allowsFallback(
            from: button,
            in: window,
            terminalWindow: window
        ))
    }

    @Test func outlineAllowsEscapeButBlocksGeneralFallback() {
        let window = NSWindow()
        let outline = NSOutlineView()
        let internalView = NSView()
        outline.addSubview(internalView)
        window.contentView = outline

        #expect(TerminalFallbackResponderPolicy.allowsEscapeFallback(
            from: internalView,
            in: window,
            terminalWindow: window
        ))
        #expect(!TerminalFallbackResponderPolicy.allowsFallback(
            from: internalView,
            in: window,
            terminalWindow: window
        ))
    }

    @Test func textFieldBlocksEscapeFallback() {
        let window = NSWindow()
        let field = NSTextField()
        window.contentView = field

        #expect(!TerminalFallbackResponderPolicy.allowsEscapeFallback(
            from: field,
            in: window,
            terminalWindow: window
        ))
    }

    @Test func nonTerminalWindowBlocksFallback() {
        let terminalWindow = NSWindow()
        let dialogWindow = NSWindow()
        let button = NSButton()
        dialogWindow.contentView = button

        #expect(!TerminalFallbackResponderPolicy.allowsEscapeFallback(
            from: button,
            in: dialogWindow,
            terminalWindow: terminalWindow
        ))
    }

    @Test func alertAndOpenPanelBlockFallback() {
        let alert = NSAlert()
        let panel = NSOpenPanel()

        #expect(!TerminalFallbackResponderPolicy.allowsEscapeFallback(
            from: alert.window.firstResponder,
            in: alert.window,
            terminalWindow: alert.window
        ))
        #expect(!TerminalFallbackResponderPolicy.allowsEscapeFallback(
            from: panel.firstResponder,
            in: panel,
            terminalWindow: panel
        ))
    }

    @Test func sheetBlocksFallback() {
        let parent = NSWindow()
        let sheet = NSWindow()
        parent.beginSheet(sheet)
        defer { parent.endSheet(sheet) }

        #expect(!TerminalFallbackResponderPolicy.allowsEscapeFallback(
            from: sheet.firstResponder,
            in: sheet,
            terminalWindow: sheet
        ))
        #expect(!TerminalFallbackResponderPolicy.allowsEscapeFallback(
            from: parent.firstResponder,
            in: parent,
            terminalWindow: parent
        ))
    }
}

/// The terminal reparents on SwiftUI overlay churn (⌘P panel, search bar) and
/// used to blindly refocus itself, killing the field the user had just opened.
@Suite("Terminal focus reclaim policy")
@MainActor
struct TerminalFocusPolicyTests {
    @Test func claimsFocusWhenWindowHasNoTextInput() {
        let window = NSWindow()
        let plain = NSView()
        window.contentView = plain
        window.makeFirstResponder(plain)

        #expect(TerminalFocusPolicy.shouldClaimFocus(in: window))
    }

    @Test func claimsFocusWhenNothingIsFocused() {
        let window = NSWindow()

        #expect(TerminalFocusPolicy.shouldClaimFocus(in: window))
    }

    @Test func doesNotClaimFocusFromTextField() {
        let window = NSWindow()
        let field = NSTextField()
        window.contentView = field
        window.makeFirstResponder(field)

        #expect(!TerminalFocusPolicy.shouldClaimFocus(in: window))
    }

    @Test func doesNotClaimFocusFromFieldEditor() {
        let window = NSWindow()
        let field = NSTextField()
        window.contentView = field
        window.makeFirstResponder(field)
        // Whatever AppKit installs for text entry — the field itself or its
        // shared field editor — must block the reclaim.
        let responder = window.firstResponder
        #expect(responder is NSTextField || responder is NSTextView)

        #expect(!TerminalFocusPolicy.shouldClaimFocus(in: window))
    }

    @Test func doesNotClaimFocusFromStandaloneTextView() {
        let window = NSWindow()
        let textView = NSTextView()
        window.contentView = textView
        window.makeFirstResponder(textView)

        #expect(!TerminalFocusPolicy.shouldClaimFocus(in: window))
    }

    @Test func missingWindowNeverClaims() {
        #expect(!TerminalFocusPolicy.shouldClaimFocus(in: nil))
    }
}

/// Clicking a split pane while the window is in the background only activates
/// the window, so ⌘F used to open search in the pane focused before ("在第二个
/// 分屏打开搜索会跳到第一个分屏").
@Suite("Background-window click focuses the clicked pane")
@MainActor
struct TerminalClickFocusTests {
    private final class Pane: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    /// Two side-by-side panes in a window that is never ordered front, so it is
    /// not key — the state the first click on a background window sees.
    private func makeWindow() -> (NSWindow, Pane, Pane) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: [.titled], backing: .buffered, defer: true
        )
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        let first = Pane(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let second = Pane(frame: NSRect(x: 100, y: 0, width: 100, height: 100))
        content.addSubview(first)
        content.addSubview(second)
        window.contentView = content
        window.makeFirstResponder(first)
        return (window, first, second)
    }

    @Test func clickOnOtherPaneInBackgroundWindowFocusesIt() {
        let (window, _, second) = makeWindow()
        #expect(!window.isKeyWindow)

        let pane = TerminalFocusPolicy.paneToFocus(Pane.self, forClickAt: NSPoint(x: 150, y: 50), in: window)

        #expect(pane === second)
    }

    @Test func clickOnAlreadyFocusedPaneLeavesFocusAlone() {
        let (window, _, _) = makeWindow()

        #expect(TerminalFocusPolicy.paneToFocus(Pane.self, forClickAt: NSPoint(x: 50, y: 50), in: window) == nil)
    }

    @Test func clickOutsideAnyPaneLeavesFocusAlone() {
        let (window, _, _) = makeWindow()

        #expect(TerminalFocusPolicy.paneToFocus(Pane.self, forClickAt: NSPoint(x: 150, y: 150), in: window) == nil)
    }
}
