import AtticKit
import SwiftUI

/// "Finder": which right-click actions appear on items in Attic.
struct FinderActionSettings: View {
    @Environment(AppModel.self) private var model
    @State private var shown: [FinderAction: Bool] = Dictionary(uniqueKeysWithValues: FinderAction.allCases.map { ($0, $0.isShown()) })

    var body: some View {
        Section("Links") {
            self.row(.copyLink)
            self.row(.privateLink)
            self.row(.shareWith)
        }
        Section("Attic") {
            self.row(.viewOnAttic)
            self.row(.fileInfo)
            self.row(.versionHistory)
        }
        Section {} footer: {
            if self.shown[.versionHistory] == false {
                Text("Version History… is hidden. It stays in File Info and on the web.")
            }
        }
        #if os(macOS)
            Section {
                self.row(.keepDownloaded)
                self.row(.removeDownload)
            } header: {
                Text("Downloads")
            } footer: {
                Text("Remove Download frees the space a file takes on this Mac. It stays in Attic and downloads again when you open it.")
            }
        #endif
    }

    @ViewBuilder
    private func row(_ action: FinderAction) -> some View {
        if action.isAlwaysShown {
            LabeledContent(action.title) { Text("Always shown").foregroundStyle(.secondary) }
        } else {
            Toggle(action.title, isOn: Binding(
                get: { self.shown[action] ?? true },
                set: { value in
                    self.shown[action] = value
                    action.setShown(value)
                    // Items carry the choice in their userInfo; re-listing picks it up.
                    Task { await self.model.domains.signalChanges() }
                },
            ))
        }
    }
}

#if DEBUG
    #Preview {
        Form { FinderActionSettings() }
            .formStyle(.grouped)
            .environment(PreviewData.model)
    }
#endif
