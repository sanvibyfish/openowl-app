import Foundation
import SwiftUI

enum AppConstants {
    // Ghostty
    static let termEnv = "xterm-ghostty"
    static let ghosttyResourcesDirEnv = "GHOSTTY_RESOURCES_DIR"

    // Layout
    static let windowMinWidth: CGFloat = 800
    static let windowMinHeight: CGFloat = 500
}

// MARK: - Design System

/// 调色盘 — REQ-011 Zed 风格 token。暗色值取自设计稿（基准），亮色是按同样层级
/// 推出来的对应值；跟随 Appearance 设置（System / Light / Dark）动态切换。
/// 终端配色不在这里：由 Ghostty 配置和主题决定。
enum AppPalette {
    // 背景层（暗色：window < card < overlay，hover / selected 叠在两者之上）
    static let windowBase = dynamic(light: 0xEDEEF0, dark: 0x0E0F11)
    static let card       = Color(nsColor: ns.card)
    static let overlay    = dynamic(light: 0xFFFFFF, dark: 0x18191C)
    static let hover      = Color(nsColor: ns.hover)
    static let selected   = dynamic(light: 0xDCDFE4, dark: 0x1D1F23)
    /// Selected row of the command palette.
    static let paletteSelected = dynamic(light: 0xD6E3F5, dark: 0x263247)

    // 线
    static let divider     = dynamic(light: 0xE0E2E5, dark: 0x1F2125)
    static let border      = dynamic(light: 0xD5D8DC, dark: 0x22252A)
    static let inputBorder = dynamic(light: 0xCDD0D5, dark: 0x26292E)
    static let chipBorder  = dynamic(light: 0xC4C8CE, dark: 0x2C2F35)

    // 文字
    static let textPrimary = Color(nsColor: ns.textPrimary)
    static let textBody    = dynamic(light: 0x33363B, dark: 0xC9CCD2)
    static let textRowIdle = dynamic(light: 0x464A51, dark: 0xB4B8BF)
    static let textMuted   = dynamic(light: 0x656A73, dark: 0x8B9099)
    static let textFaint   = dynamic(light: 0x787D86, dark: 0x80858E)

    // 强调色：聚焦边框（50%）+ 3pt 光晕（8%）、链接
    static let accent = Color(nsColor: ns.accent)

    // 状态色
    static let warning  = dynamic(light: 0xA86F12, dark: 0xE0A84E)
    static let added    = dynamic(light: 0x2C8544, dark: 0x7FBF8E)
    static let modified = dynamic(light: 0xA36C17, dark: 0xD9A75A)
    static let deleted  = dynamic(light: 0xC23F4A, dark: 0xE5787F)

    // 警告横幅（磁盘变更等）
    static let warningBannerBackground = dynamic(light: 0xFBF1DD, dark: 0x2A2416)
    static let warningBannerBorder     = dynamic(light: 0xEBD4A5, dark: 0x3A2E1A)
    static let warningBannerText       = dynamic(light: 0x5A410E, dark: 0xF0D7A8)

    // 主按钮（Commit、Stage file）
    static let primaryButton     = dynamic(light: 0x2F6EBF, dark: 0x2B4A78)
    static let primaryButtonText = dynamic(light: 0xFFFFFF, dark: 0xE6EEFB)

    // 旧角色名 → 新 token。现有视图按这些名字取色，换值即换新外观；
    // 后续任务改到具体 token 后再删。
    static let base          = card        // 面板内容区
    static let surface       = hover       // 悬停、小胶囊底色
    static let elevated      = windowBase  // 工具栏 / 状态栏等外框
    static let textSecondary = textMuted
    static let textTertiary  = textFaint

    // Agent 状态（REQ-005）：工作中 = accent，等你 = warning（琥珀），做完 = added（绿）；
    // 这里只放 Agents 行任务说明的文字色（暗色值来自设计稿 #9a9fa8）
    static let agentTask = dynamic(light: 0x5F646C, dark: 0x9A9FA8)

    // 远程接管（REQ-010）— 青色只用于"pane 正被远程使用"，暗色值来自 REQ-011 设计稿
    static let remote                 = dynamic(light: 0x17766B, dark: 0x5CC8B8)
    static let remoteBorder           = dynamic(light: 0x5BB3A7, dark: 0x2F7A6F)
    static let remoteBannerBackground = dynamic(light: 0xE3F4F1, dark: 0x12302C)
    static let remoteBannerBorder     = dynamic(light: 0xB9E1DA, dark: 0x1D4A43)
    static let remoteBannerText       = dynamic(light: 0x0F3F38, dark: 0xC9F0EA)
    static let remoteBannerSecondary  = dynamic(light: 0x2F6B63, dark: 0x8FCFC5)
    static let remoteButtonText       = dynamic(light: 0xFFFFFF, dark: 0x08201D)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: dynamicNS(light: light, dark: dark))
    }

    private static func dynamicNS(light: UInt32, dark: UInt32) -> NSColor {
        func color(_ hex: UInt32) -> NSColor {
            NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        }
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(dark) : color(light)
        }
    }

    // NSColor 变体 — 供 CodeEditSourceEditor 等需要 NSColor 的 API 使用；同名 Color token 由这里派生
    enum ns {
        static let card: NSColor        = dynamicNS(light: 0xFFFFFF, dark: 0x141518)
        static let hover: NSColor       = dynamicNS(light: 0xE4E6E9, dark: 0x1C1E22)
        static let textPrimary: NSColor = dynamicNS(light: 0x1C1E21, dark: 0xE6E7EA)
        static let accent: NSColor      = dynamicNS(light: 0x2F6EBF, dark: 0x74ADE8)
    }
}

enum AppFonts {
    // MARK: - Semantic fonts (macOS 26+ scales with Dynamic Type, older macOS keeps fixed size)

    static var title: Font {
        if #available(macOS 26, *) { return .headline }
        return .system(size: 16, weight: .semibold)
    }
    /// Section labels ("Spaces", "Worktrees") — 12/500, sentence case, no tracking.
    static var sectionHeader: Font {
        if #available(macOS 26, *) { return .callout.weight(.medium) }
        return .system(size: 12, weight: .medium)
    }
    static var primaryLabel: Font {
        if #available(macOS 26, *) { return .callout.weight(.medium) }
        return .system(size: 12, weight: .medium)
    }
    static var secondaryLabel: Font {
        if #available(macOS 26, *) { return .subheadline }
        return .system(size: 11)
    }
    static var body: Font {
        if #available(macOS 26, *) { return .callout }
        return .system(size: 12)
    }
    static var caption: Font {
        if #available(macOS 26, *) { return .caption }
        return .system(size: 10)
    }
    static var statusBar: Font {
        if #available(macOS 26, *) { return .callout }
        return .system(size: 12)
    }
    /// Keyboard hints and meta badges — 11/500.
    static var meta: Font {
        if #available(macOS 26, *) { return .subheadline.weight(.medium) }
        return .system(size: 11, weight: .medium)
    }

    // Intentionally fixed: 9pt badge is too small for any semantic font
    static let badge = Font.system(size: 9, weight: .medium)

    // MARK: - Fixed-size fonts (alignment-critical, always monospaced)

    static let diffCode   = Font.system(size: 11, design: .monospaced)
    static let diffMeta   = Font.system(size: 9, weight: .bold, design: .monospaced)

    // MARK: - Icon sizing (used for SF Symbol sizing in toolbars/buttons)

    static let toolbarIcon = Font.system(size: 10)
    static let smallIcon   = Font.system(size: 9)
    static let tinyIcon    = Font.system(size: 8)
}

enum AppSpacing {
    /// Rows, tab chips, buttons.
    static let cornerRadius: CGFloat = 7
    /// Keyboard hints, badges.
    static let cornerRadiusSmall: CGFloat = 5
    /// Tool headers inside the Changes panel (toolbar, diff header).
    static let headerHeight: CGFloat = 28
    static let statusBarHeight: CGFloat = 30
    static let listRowHeight: CGFloat = 26

    // REQ-011 layout
    static let sidebarWidth: CGFloat = 260
    static let sidebarWidthRange: ClosedRange<CGFloat> = 220...360
    static let inspectorWidth: CGFloat = 340
    static let inspectorWidthRange: ClosedRange<CGFloat> = 280...560
    static let cardCornerRadius: CGFloat = 10
    /// Gap around and between cards.
    static let cardGutter: CGFloat = 10
    static let cardHeaderHeight: CGFloat = 36
    static let overlayCornerRadius: CGFloat = 12
    static let tabRowHeight: CGFloat = 48
    static let tabChipHeight: CGFloat = 28
    static let tabChipCornerRadius: CGFloat = 7
}

/// Motion tokens (REQ-011). Under Reduce Motion every one of them becomes a
/// plain fade of the same length: use `animation(reduceMotion:)` and
/// `transition(_:reduceMotion:)` with `@Environment(\.accessibilityReduceMotion)`.
enum AppMotion {
    case hover
    case focus
    case selection
    case tabChip
    case inspector
    case sidebar
    case paletteIn
    case paletteOut
    case chevron
    /// Markdown Source / Preview cross-fade.
    case viewMode

    var duration: TimeInterval {
        switch self {
        case .hover: 0.08
        case .focus: 0.12
        case .selection: 0.18
        case .tabChip: 0.16
        case .inspector: 0.22
        case .sidebar: 0.24
        case .paletteIn: 0.14
        case .paletteOut: 0.10
        case .chevron: 0.16
        case .viewMode: 0.14
        }
    }

    var animation: Animation {
        switch self {
        case .hover, .focus, .chevron, .paletteIn, .paletteOut, .viewMode:
            .easeOut(duration: duration)
        case .inspector:
            .spring(response: 0.28, dampingFraction: 0.9)
        case .selection, .tabChip, .sidebar:
            .spring(duration: duration, bounce: 0)
        }
    }

    /// Agent status glyphs (REQ-005): one spinner turn, one needs-you pulse.
    /// Both stand still under Reduce Motion.
    static let agentSpinPeriod: TimeInterval = 0.9
    static let agentPulsePeriod: TimeInterval = 1.4

    func animation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: duration) : animation
    }

    static func transition(_ transition: AnyTransition, reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : transition
    }
}

// MARK: - Editor Theme Colors (syntax highlighting — precise values, not semantic)

enum AppEditorTheme {
    static let selection  = NSColor(calibratedRed: 0.25, green: 0.35, blue: 0.5, alpha: 0.4)
    static let keyword    = NSColor(calibratedRed: 0.8, green: 0.4, blue: 0.8, alpha: 1.0)
    static let command    = NSColor(calibratedRed: 0.4, green: 0.7, blue: 0.9, alpha: 1.0)
    static let type       = NSColor(calibratedRed: 0.4, green: 0.8, blue: 0.7, alpha: 1.0)
    static let attribute  = NSColor(calibratedRed: 0.7, green: 0.6, blue: 0.4, alpha: 1.0)
    static let variable   = NSColor(calibratedRed: 0.5, green: 0.7, blue: 0.9, alpha: 1.0)
    static let value      = NSColor(calibratedRed: 0.9, green: 0.7, blue: 0.4, alpha: 1.0)
    static let number     = value
    static let string     = NSColor(calibratedRed: 0.9, green: 0.5, blue: 0.5, alpha: 1.0)
    static let character  = string
    static let comment    = NSColor(calibratedRed: 0.5, green: 0.6, blue: 0.5, alpha: 1.0)
    static let invisibles = NSColor(white: 0.5, alpha: 0.3)
}

// MARK: - Git Graph Lane Colors (data visualization palette)

enum AppGraphColors {
    static let lanes: [Color] = [
        Color(red: 0.31, green: 0.79, blue: 0.69),  // teal
        Color(red: 0.81, green: 0.57, blue: 0.47),  // salmon
        Color(red: 0.34, green: 0.61, blue: 0.84),  // blue
        Color(red: 0.86, green: 0.86, blue: 0.67),  // yellow
        Color(red: 0.77, green: 0.52, blue: 0.75),  // magenta
        Color(red: 0.61, green: 0.86, blue: 0.99),  // light blue
        Color(red: 0.84, green: 0.73, blue: 0.49),  // gold
        Color(red: 0.71, green: 0.81, blue: 0.66),  // green
        Color(red: 0.82, green: 0.41, blue: 0.41),  // red
        Color(red: 0.38, green: 0.55, blue: 0.31),  // dark green
    ]
}
