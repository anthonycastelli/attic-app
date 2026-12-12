import AtticAPI
import AtticKit
import SwiftUI

/// How much of their quota someone has used, tinted as they near it.
public struct QuotaBar: View {
    let user: UserDTO

    public init(user: UserDTO) {
        self.user = user
    }

    var tint: Color {
        switch self.user.quotaLevel {
        case .normal: .accentColor
        case .warning: .orange
        case .critical, .full: .red
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let fraction = self.user.quotaFraction {
                ProgressView(value: min(fraction, 1))
                    .tint(self.tint)
                    .accessibilityLabel(Text("Storage used"))
            }
            Text(self.user.usageSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
