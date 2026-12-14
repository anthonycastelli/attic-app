import AtticAPI
import AtticKit
import SwiftUI

/// Comments on one file or folder, oldest first, with a box to add one.
struct CommentsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: ItemDTO

    @State private var comments: [CommentDTO]?
    @State private var draft = ""
    @State private var sending = false
    @State private var error: String?
    @FocusState private var composing: Bool

    var body: some View {
        NavigationStack {
            List {
                ForEach(self.comments ?? []) { comment in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(comment.authorName).font(.subheadline.weight(.semibold))
                            Text(comment.createdAt.formatted(.relative(presentation: .named)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(verbatim: comment.body)
                    }
                    .swipeActions {
                        if comment.canDelete {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                Task { await self.delete(comment) }
                            }
                        }
                    }
                }
            }
            .overlay {
                if self.comments == nil {
                    ProgressView()
                } else if self.comments?.isEmpty == true {
                    ContentUnavailableView("No Comments", systemImage: "bubble.left.and.bubble.right",
                                           description: Text("Type @ and someone's username to let them know."))
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Add a comment", text: self.$draft, axis: .vertical)
                        .lineLimit(1 ... 5)
                        .focused(self.$composing)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.background.secondary, in: .rect(cornerRadius: 18))
                    Button {
                        Task { await self.send() }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.title)
                    }
                    .disabled(self.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || self.sending)
                    .accessibilityLabel(Text("Send"))
                }
                .padding()
                .background(.bar)
            }
            .navigationTitle(self.item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { self.dismiss() } }
            }
            .task { await self.load() }
            .refreshable { await self.load() }
            .alert("Couldn't Send", isPresented: Binding(get: { self.error != nil }, set: { if !$0 { self.error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(self.error ?? "")
            }
        }
    }

    private func load() async {
        do {
            self.comments = try await self.model.client?.comments(on: self.item.id) ?? []
        } catch {
            self.comments = self.comments ?? []
            self.error = error.localizedDescription
        }
    }

    private func send() async {
        self.sending = true
        defer { self.sending = false }
        do {
            try await self.model.client?.addComment(self.draft, on: self.item.id)
            self.draft = ""
            await self.load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func delete(_ comment: CommentDTO) async {
        do {
            try await self.model.client?.deleteComment(comment.id)
            withAnimation { self.comments?.removeAll { $0.id == comment.id } }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Request Files…: a link anyone can use to send files into a folder, then the share sheet.
struct RequestFilesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let folderID: UUID
    let folderName: String

    @State private var days = 7
    @State private var link: ShareLinkDTO?
    @State private var working = false
    @State private var error: String?
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Form {
                if let link {
                    Section {
                        Text(verbatim: link.url.absoluteString)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                        Button(self.copied ? "Copied" : "Copy Link", systemImage: self.copied ? "checkmark" : "document.on.document") {
                            UIPasteboard.general.url = link.url
                            self.copied = true
                        }
                        ShareLink(item: link.url) { Label("Share…", systemImage: "square.and.arrow.up") }
                    } footer: {
                        Text("Send this link to the people you want files from. Turn it off any time in Shared.")
                    }
                } else {
                    Section {
                        Picker("Accept files for", selection: self.$days) {
                            Text("7 Days").tag(7)
                            Text("30 Days").tag(30)
                            Text("Until I Turn It Off").tag(0)
                        }
                    } footer: {
                        Text("Anyone with the link can send files into \(self.folderName), without an account. They can't see what's already in it. You'll see who sent what in Activity.")
                    }
                }
            }
            .navigationTitle("Request Files")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if self.link == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { self.dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Create Link") { Task { await self.create() } }.disabled(self.working)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { self.dismiss() } }
                }
            }
            .alert("Couldn't Make the Link", isPresented: Binding(get: { self.error != nil }, set: { if !$0 { self.error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(self.error ?? "")
            }
        }
    }

    private func create() async {
        self.working = true
        defer { self.working = false }
        do {
            self.link = try await self.model.client?.requestFiles(into: self.folderID, forDays: self.days)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Notifications from the server: uploads to shared folders, comments, mentions and files
/// sent through file requests. Kept in the app model so the tab can show a badge.
@MainActor
@Observable
final class ServerActivity {
    var notifications: [NotificationDTO] = []
    var unreadCount = 0

    func load(_ client: AtticClient?) async {
        guard let client, let page = try? await client.notifications() else { return }
        self.notifications = page.notifications
        self.unreadCount = page.unreadCount
        // Seen here: the background check won't announce these again.
        await ActivityAlerts.shared.record(page, post: false)
    }

    func markAllRead(_ client: AtticClient?) async {
        guard self.unreadCount > 0, let client, let page = try? await client.markNotificationsRead() else { return }
        self.unreadCount = page.unreadCount
        await ActivityAlerts.shared.clearDelivered()
    }

    static func symbol(_ kind: NotificationDTO.Kind) -> String {
        switch kind {
        case .added: "plus.rectangle.on.folder"
        case .comment: "bubble.left"
        case .mention: "at"
        case .fileRequest: "tray.and.arrow.down"
        default: "bell"
        }
    }
}

#if DEBUG
    #Preview("Comments") {
        CommentsView(item: PreviewData.file)
            .environment(PreviewData.model)
    }

    #Preview("Request files") {
        RequestFilesView(folderID: PreviewData.folder.id, folderName: PreviewData.folder.name)
            .environment(PreviewData.model)
    }
#endif
