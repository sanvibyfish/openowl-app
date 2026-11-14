import SwiftUI

/// Main column (REQ-011). With the terminal in front: the content as is, each
/// terminal pane draws its own card (`TerminalTabContentView`); with a file
/// tab in front: `EditorCard`; with the diff tab in front: `DiffCard`, both
/// inside one bordered card. All three stay mounted and `EditorStore.front`
/// (plus `isDiffActive`) flips which one is visible.
struct MainCard<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(EditorStore.self) private var editorStore

    var body: some View {
        let showsEditor = editorStore.front == .editor
        let showsDiff = showsEditor && editorStore.isDiffActive
        let shape = RoundedRectangle(cornerRadius: AppSpacing.cardCornerRadius, style: .continuous)

        ZStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(showsEditor ? 0 : 1)
                .allowsHitTesting(!showsEditor)
                .accessibilityHidden(showsEditor)

            ZStack {
                EditorCard()
                    .opacity(showsEditor && !showsDiff ? 1 : 0)
                    .allowsHitTesting(showsEditor && !showsDiff)
                    .accessibilityHidden(!showsEditor || showsDiff)

                DiffCard()
                    .opacity(showsDiff ? 1 : 0)
                    .allowsHitTesting(showsDiff)
                    .accessibilityHidden(!showsDiff)
            }
            .background(AppPalette.card)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(AppPalette.border, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .opacity(showsEditor ? 1 : 0)
        }
    }
}
