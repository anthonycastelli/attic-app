import AtticAPI
import AtticKit
import SwiftUI

/// "Public links expire": how long this person's new public links last. Stored on the server
/// with the account, so the Mac, the iPhone and Copy Attic Link in Finder all use it.
struct LinkExpirySection: View {
    @Environment(AppModel.self) private var model
    /// `nil` while loading: the picker shows but waits.
    @State private var preferences: LinkPreferencesDTO?
    /// A server too old to have the setting: the section hides.
    @State private var isUnsupported = false
    @State private var error: String?

    var body: some View {
        if !self.isUnsupported {
            Section {
                if let preferences {
                    Picker("Public links expire", selection: Binding(
                        get: { preferences.publicLinkExpiryDays },
                        set: { self.save($0) },
                    )) {
                        ForEach(LinkPreferencesDTO.choices, id: \.self) { days in
                            Text(Self.label(days))
                                .tag(days)
                                .selectionDisabled(!preferences.allows(days))
                        }
                    }
                } else {
                    // Kept on the server: until it answers there's no value to show.
                    LabeledContent("Public links expire") {
                        if self.model.route == .offline { Text("Unavailable offline") } else { ProgressView().controlSize(.small) }
                    }
                }
            } header: {
                Text("Links")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                    Text(Self.footer(self.preferences))
                }
            }
            // Loads again when the connection comes back.
            .task(id: self.model.route) { await self.load() }
        }
    }

    private func load() async {
        guard self.preferences == nil, let client = self.model.client else { return }
        do {
            self.preferences = try await client.linkPreferences()
        } catch let error as AtticClientError where error.code == .notFound {
            self.isUnsupported = true
        } catch {
            // Offline or unreachable: the row says so, and the next connection retries.
        }
    }

    static func label(_ days: Int) -> String {
        days == 0 ? String(localized: "Never") : String(localized: "After \(days) Days")
    }

    static func footer(_ preferences: LinkPreferencesDTO?) -> String {
        let note = String(localized: "Applies to new links from Copy Attic Link on all your devices. Links you've already made keep their dates.")
        guard let preferences, preferences.maxLinkExpiryDays > 0 else { return note }
        return note + " " + String(localized: "Your server allows links up to \(preferences.maxLinkExpiryDays) days.")
    }

    private func save(_ days: Int) {
        guard let client = self.model.client, let previous = self.preferences else { return }
        // Shown at once; put back if the server says no.
        self.preferences?.publicLinkExpiryDays = days
        self.error = nil
        Task {
            do {
                self.preferences = try await client.setPublicLinkExpiry(days: days)
            } catch {
                self.preferences = previous
                self.error = error.localizedDescription
            }
        }
    }
}

#if DEBUG
    #Preview {
        Form { LinkExpirySection() }
            .formStyle(.grouped)
            .environment(PreviewData.model)
    }
#endif
