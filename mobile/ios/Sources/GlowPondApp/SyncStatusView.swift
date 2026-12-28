import Foundation
import GlowPondCore

#if canImport(SwiftUI)
import SwiftUI

/// Small, quiet indicator of sanctuary sync status.
@available(iOS 16.0, macOS 13.0, *)
public struct SyncStatusView: View {
    private let presentation: SyncStatusPresentation
    private let onRetry: (() -> Void)?

    public init(presentation: SyncStatusPresentation, onRetry: (() -> Void)? = nil) {
        self.presentation = presentation
        self.onRetry = onRetry
    }

    public init(status: SyncStatus, now: Date = Date(), onRetry: (() -> Void)? = nil) {
        self.init(presentation: SyncStatusPresentation.make(for: status, now: now), onRetry: onRetry)
    }

    private var toneColor: Color {
        switch presentation.tone {
        case .calm: return Color(red: 0.56, green: 0.74, blue: 0.66)
        case .active: return Color(red: 0.62, green: 0.72, blue: 0.80)
        case .waiting: return Color(red: 0.78, green: 0.72, blue: 0.56)
        case .attention: return Color(red: 0.82, green: 0.62, blue: 0.56)
        }
    }

    public var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(toneColor)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(presentation.title)
                    .font(.subheadline)
                Text(presentation.detail)
                    .font(.caption)
                    .opacity(0.8)
            }
            Spacer(minLength: 8)
            if presentation.showsRetry, let onRetry {
                Button("Try now", action: onRetry)
                    .font(.caption)
                    .frame(minWidth: 48, minHeight: 48)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().fill(toneColor.opacity(0.14)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(presentation.accessibilityLabel)
    }
}
#endif
