import SwiftUI

/// Teal frame + compact banner over a remote-owned pane that is not the
/// focused pane of its tab. The focused pane's takeover shows as the full
/// banner under the main card header instead (`MainCard`). Reads
/// `remoteOwners` itself so a takeover only re-renders this overlay, not the
/// pane hosting the terminal view.
struct RemoteTakeoverOverlay: View {
    let paneID: UUID
    let isFocusedPane: Bool

    @Environment(GhosttyAppManager.self) private var ghosttyManager

    var body: some View {
        if !isFocusedPane, let owner = ghosttyManager.remoteOwners[paneID] {
            RemoteTakeoverBanner(owner: owner, isCompact: true) {
                ghosttyManager.takeBackRemoteSize(paneID: paneID)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .overlay {
                Rectangle()
                    .strokeBorder(AppPalette.remoteBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct RemoteTakeoverBanner: View {
    let owner: RemoteOwner
    /// Narrow split panes: no "click to take back" hint, tighter padding.
    var isCompact = false
    let onTakeBack: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            pulseDot

            Text(owner.pinned ? "Viewed remotely" : "Controlled remotely")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppPalette.remoteBannerText)
                .lineLimit(1)
                .fixedSize()

            TimelineView(.everyMinute) { context in
                Text(Self.detail(for: owner, now: context.date))
                    .font(.system(size: 12))
                    .foregroundStyle(AppPalette.remoteBannerSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if !owner.pinned {
                if !isCompact {
                    Text("Click the pane or type to take back")
                        .font(.system(size: 12))
                        .foregroundStyle(AppPalette.remoteBannerSecondary)
                        .lineLimit(1)
                        .layoutPriority(-1)
                }

                Button(action: onTakeBack) {
                    Text("Take back")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppPalette.remoteButtonText)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(AppPalette.remote)
                        )
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
        }
        .padding(isCompact
                 ? EdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 6)
                 : EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 10))
        .background(AppPalette.remoteBannerBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(AppPalette.remoteBannerBorder)
                .frame(height: 1)
        }
    }

    /// 1.6s pulse; a still dot under Reduce Motion.
    @ViewBuilder
    private var pulseDot: some View {
        let dot = Circle()
            .fill(AppPalette.remote)
            .frame(width: 7, height: 7)
        if reduceMotion {
            dot
        } else {
            dot.phaseAnimator([1.0, 0.35]) { view, opacity in
                view.opacity(opacity)
            } animation: { _ in
                .easeInOut(duration: 0.8)
            }
        }
    }

    /// "openowl attach · 47×22 · 18 min"; a pinned viewer has no size of its own.
    static func detail(for owner: RemoteOwner, now: Date) -> String {
        var parts = ["openowl attach"]
        if !owner.pinned { parts.append("\(owner.cols)×\(owner.rows)") }
        parts.append(durationLabel(since: owner.since, now: now))
        return parts.joined(separator: " · ")
    }

    static func durationLabel(since: Date, now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(since) / 60))
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}
