import AtticAPI
import AtticKit
import SwiftUI

/// How much of their space someone has used, tinted as they near it: orange at 80%, red at 95%.
/// The space is their quota, or the server's disk when they have none.
public struct QuotaBar: View {
    let user: UserDTO

    public init(user: UserDTO) {
        self.user = user
    }

    var tint: Color {
        switch self.user.storageLevel {
        case .normal: .accentColor
        case .warning: .orange
        case .critical, .full: .red
        }
    }

    var warning: LocalizedStringResource? {
        switch self.user.storageLevel {
        case .normal: nil
        case .warning, .critical: LocalizedStringResource("Almost full", bundle: .atURL(Bundle.module.bundleURL))
        case .full: LocalizedStringResource("Full", bundle: .atURL(Bundle.module.bundleURL))
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let fraction = self.user.storageFraction {
                ProgressView(value: min(fraction, 1))
                    .tint(self.tint)
                    .animation(.spring(duration: 0.35, bounce: 0), value: fraction)
                    .accessibilityLabel(Text("Storage used", bundle: .module))
                    .accessibilityValue(Text(self.user.usageSummary))
            }
            HStack(spacing: 6) {
                Text(self.user.usageSummary)
                    .foregroundStyle(.secondary)
                // The color alone fades in an inactive window and says nothing to VoiceOver.
                if let warning = self.warning {
                    Spacer(minLength: 0)
                    Label { Text(warning) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                        .foregroundStyle(self.tint)
                        .fontWeight(.medium)
                }
            }
            .font(.caption)
        }
    }
}

#Preview {
    let user = { (used: Int64) in
        UserDTO(
            id: UUID(), username: "alex", displayName: "Alex Smith", email: nil, role: .owner,
            quotaBytes: 200_000_000_000, usedBytes: used, canSharePublic: true, status: .active,
            rootItemID: UUID(), lastSeenAt: nil,
        )
    }
    return Form {
        QuotaBar(user: user(60_000_000_000))
        QuotaBar(user: user(185_000_000_000))
        QuotaBar(user: user(199_500_000_000))
    }
}
