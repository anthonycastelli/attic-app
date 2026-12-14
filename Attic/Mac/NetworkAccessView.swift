import AtticKit
import SwiftUI

/// "Allow Attic on Your Network": asks for Local Network access now, while setting up,
/// so macOS doesn't ask later when Finder first syncs or a right-click action runs.
struct NetworkAccessView: View {
    var onBack: () -> Void
    var onContinue: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var access = LocalNetworkAccess()
    @State private var isRequesting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Allow Attic on Your Network")
                    .font(.largeTitle.bold())
                Text("At home, Attic talks straight to your server, so files move at the speed of your network. macOS asks once whether Attic may do that. It covers Finder and the right-click actions too.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            GroupBox {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: self.symbol)
                        .foregroundStyle(self.access.state == .allowed ? .green : .secondary)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Local Network").font(.headline)
                        Text(self.access.summary)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    switch self.access.state {
                    case .unknown:
                        Button("Allow…") { self.isRequesting = true }
                    case .asking:
                        ProgressView().controlSize(.small)
                    case .denied:
                        Button("Open System Settings") {
                            if let url = LocalNetworkAccess.settingsURL { self.openURL(url) }
                        }
                    case .allowed, .notAtHome:
                        EmptyView()
                    }
                }
                .padding(6)
            }

            HStack {
                Button("Back", action: self.onBack)
                Spacer()
                Button("Continue", action: self.onContinue)
                    .keyboardShortcut(.defaultAction)
            }
        }
        // Runs while the screen is up, so turning it on in System Settings shows here.
        .task(id: self.isRequesting) {
            guard self.isRequesting else { return }
            await self.access.request(homeURL: self.model.account?.lanURL)
        }
    }

    private var symbol: String {
        switch self.access.state {
        case .allowed: "checkmark.circle.fill"
        case .denied: "exclamationmark.triangle"
        default: "network"
        }
    }
}

#if DEBUG
    #Preview {
        NetworkAccessView(onBack: {}, onContinue: {})
            .environment(PreviewData.model)
    }
#endif
