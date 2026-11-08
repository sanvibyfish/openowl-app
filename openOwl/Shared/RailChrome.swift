import SwiftUI

/// Chrome tokens for the right RightDockRail (Muxy-style quiet rail).
enum RailChrome {
    static let rightWidth: CGFloat = 40
    static let iconRowHeight: CGFloat = 40
    static let accentBarWidth: CGFloat = SelectableRowMetrics.accentBarWidth
    static let iconCornerRadius: CGFloat = 8
}

/// Vertical icon strip button used by the right rail.
struct RailStripButton<Label: View>: View {
    let width: CGFloat
    let isSelected: Bool
    let help: String
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    RoundedRectangle(cornerRadius: RailChrome.iconCornerRadius, style: .continuous)
                        .fill(rowBackground)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)

                    label()
                        .foregroundStyle(isSelected ? AppPalette.accent : AppPalette.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(isSelected ? AppPalette.accent : Color.clear)
                        .frame(width: RailChrome.accentBarWidth, height: 18)
                        .padding(.leading, 3)
                }
                .frame(width: width, height: RailChrome.iconRowHeight)

            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var rowBackground: Color {
        if isSelected { return AppPalette.accent.opacity(0.12) }
        if hovering { return AppPalette.surface }
        return .clear
    }
}
