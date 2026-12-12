import SwiftUI

/// The right-click actions pane; filled in with sharing.
struct FinderActionSettings: View {
    var body: some View {
        Section {
            Text("Right-click actions arrive with sharing.").foregroundStyle(.secondary)
        }
    }
}

/// The admin pane; filled in with the admin console.
struct AdminSettings: View {
    var body: some View {
        Section {
            Text("Server administration arrives with the admin console.").foregroundStyle(.secondary)
        }
    }
}
