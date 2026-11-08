import AppKit
import Testing
@testable import openOwl

/// ⌘1–9 picks a tab of the current Space, ⌃1–9 a Space (REQ-011).
@Suite("NumberShortcut")
struct NumberShortcutTests {

    @Test func commandDigit_isZeroBasedTab() {
        #expect(NumberShortcut(characters: "1", flags: [.command]) == .tab(0))
        #expect(NumberShortcut(characters: "9", flags: [.command]) == .tab(8))
    }

    @Test func controlDigit_isZeroBasedSpace() {
        #expect(NumberShortcut(characters: "1", flags: [.control]) == .space(0))
        #expect(NumberShortcut(characters: "4", flags: [.control]) == .space(3))
    }

    /// Device-dependent bits (caps lock, numeric pad) must not block a match.
    @Test func ignoresNonShortcutModifierBits() {
        #expect(NumberShortcut(characters: "2", flags: [.command, .capsLock, .numericPad]) == .tab(1))
    }

    @Test func otherModifierCombinations_doNotMatch() {
        #expect(NumberShortcut(characters: "1", flags: [.command, .shift]) == nil)
        #expect(NumberShortcut(characters: "1", flags: [.command, .control]) == nil)
        #expect(NumberShortcut(characters: "1", flags: [.command, .option]) == nil)
        #expect(NumberShortcut(characters: "1", flags: [.control, .option]) == nil)
        #expect(NumberShortcut(characters: "1", flags: []) == nil)
    }

    @Test func nonDigitsAndZero_doNotMatch() {
        #expect(NumberShortcut(characters: "0", flags: [.command]) == nil)
        #expect(NumberShortcut(characters: "t", flags: [.command]) == nil)
        #expect(NumberShortcut(characters: "10", flags: [.command]) == nil)
        #expect(NumberShortcut(characters: nil, flags: [.control]) == nil)
    }
}
