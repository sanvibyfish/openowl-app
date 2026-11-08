import SwiftUI

/// 统一分区标题样式 — 句首大写（调用方给什么就显示什么）、12/500、tertiary 色
struct SectionTitle: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(AppFonts.sectionHeader)
            .foregroundStyle(AppPalette.textTertiary)
    }
}
