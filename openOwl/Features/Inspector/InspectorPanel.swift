import AppKit
import SwiftUI

/// Card-styled panel right of the main card (REQ-011): Files or Changes.
/// Both views stay mounted so their `@State` (editor tabs, commit drafts,
/// scroll positions) survives tab switches and collapsing; the host keeps the
/// panel itself mounted at width 0 while collapsed.
struct InspectorPanel: View {
    @Environment(InspectorStore.self) private var inspector

    /// Main column width, for the resize cap.
    let hostWidth: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppSpacing.cardCornerRadius, style: .continuous)

        ZStack {
            NavigationStack {
                FileExplorerView()
                    .accessibilityHidden(inspector.activeTab != .files)
            }
            .opacity(inspector.activeTab == .files ? 1 : 0)
            .allowsHitTesting(inspector.activeTab == .files)

            NavigationStack {
                GitChangesView()
                    .accessibilityHidden(inspector.activeTab != .changes)
            }
            .opacity(inspector.activeTab == .changes ? 1 : 0)
            .allowsHitTesting(inspector.activeTab == .changes)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppPalette.card)
        .clipShape(shape)
        .overlay(shape.strokeBorder(AppPalette.border, lineWidth: 1))
        // The handle fills the gutter between the card and the panel.
        .overlay(alignment: .leading) {
            if !inspector.isFullscreen {
                ResizeHandle(
                    // Drag from the edge the user can see: `width` is a stored
                    // preference that effectiveWidth may floor or cap.
                    currentWidth: inspector.effectiveWidth(hostWidth: hostWidth),
                    onResizeStart: { inspector.beginInteractiveResize() },
                    onResize: { inspector.setWidth($0, hostWidth: hostWidth) },
                    onResizeEnd: { inspector.endInteractiveResize() }
                )
                .frame(width: AppSpacing.cardGutter)
                .offset(x: -AppSpacing.cardGutter)
            }
        }
    }
}

// MARK: - Resize Handle

/// Invisible hit zone in the gutter left of the panel. Reports an absolute
/// proposed width (width at drag start + cumulative translation) so the
/// gesture is immune to view rebuilds — a delta-based @GestureState version
/// produced visible jitter as the panel rebuilt on every width change.
private struct ResizeHandle: View {
    let currentWidth: CGFloat
    let onResizeStart: () -> Void
    let onResize: (CGFloat) -> Void
    let onResizeEnd: () -> Void

    @State private var dragStartWidth: CGFloat?
    @State private var hovering = false

    var body: some View {
        Rectangle()
            .fill(Color.clear)
            .overlay(
                Rectangle()
                    .fill(hovering ? AppPalette.accent.opacity(0.4) : Color.clear)
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
            )
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                // .global is critical: as the panel grows the handle moves
                // left with it, and a .local coordinate space would make the
                // mouse appear to teleport relative to the handle each frame,
                // producing a feedback-loop jitter.
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        if dragStartWidth == nil {
                            dragStartWidth = currentWidth
                            onResizeStart()
                        }
                        // Handle is on the LEFT edge: dragging left makes the
                        // panel wider, so subtract the (negative) translation.
                        let proposed = (dragStartWidth ?? currentWidth) - value.translation.width
                        onResize(proposed)
                    }
                    .onEnded { _ in
                        dragStartWidth = nil
                        onResizeEnd()
                    }
            )
    }
}
