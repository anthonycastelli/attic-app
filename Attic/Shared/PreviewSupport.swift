#if DEBUG
    import AtticAPI
    import AtticKit
    import AtticSampleData
    import Foundation

    /// What the views' `#Preview`s show: the Smith family's Attic from `SampleData`.
    /// Nothing here reads or writes the real sign-in, and nothing reaches a server: views
    /// that load show their empty or error state, and the rest show the sample data.
    enum PreviewData {
        /// Signed in as Alex, the owner, at home.
        static var model: AppModel { AppModel(snapshotClient: SampleData.client, account: SampleData.account) }
        /// Signed out, as on the welcome screens.
        static var signedOut: AppModel { AppModel(snapshotClient: nil, account: nil) }

        static var file: ItemDTO {
            var file = SampleData.rootChildren[3]
            file.isStarred = true
            return file
        }

        static var folder: ItemDTO { SampleData.rootChildren[0] }

        #if os(iOS)
            /// Activity with two unread notifications and one read.
            static var activity: ServerActivity {
                let activity = ServerActivity()
                activity.notifications = SampleData.notifications
                activity.unreadCount = SampleData.notifications.count { $0.readAt == nil }
                return activity
            }
        #endif

        static var invite: InviteDetails {
            InviteDetails(user: SampleData.riley, code: "ABCD-EFGH", url: URL(string: "https://attic.smithfamily.net/join/ABCD-EFGH")!)
        }

        /// Connected to the sample server, ready for a username and password.
        static var signIn: SignInModel {
            let signIn = SignInModel()
            signIn.connect(to: SampleData.probe)
            return signIn
        }

        static var recents: [ActivityLog.Entry] {
            [
                ActivityLog.Entry(kind: .uploaded, name: "Kitchen remodel.key", at: .now.addingTimeInterval(-300)),
                ActivityLog.Entry(kind: .downloaded, name: "Taxes 2025.pdf", at: .now.addingTimeInterval(-3600)),
                ActivityLog.Entry(kind: .linkCopied, name: "Lake House 2026", at: .now.addingTimeInterval(-86400)),
            ]
        }
    }
#endif
