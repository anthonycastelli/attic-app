import AtticKit
import AtticUI
import SwiftUI

/// The iPhone app's first screen. Signed out, it connects; signed in, it browses.
struct PhoneRootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch self.model.phase {
        case .signedOut:
            PhoneWelcomeView()
        case .signedIn:
            NavigationStack {
                List {
                    if let account = self.model.account {
                        Section(account.serverName) {
                            Text(self.model.route.label)
                            QuotaBar(user: account.user)
                        }
                    }
                    Button("Sign Out", role: .destructive) {
                        Task { await self.model.signOut() }
                    }
                }
                .navigationTitle("Attic")
            }
        }
    }
}

/// Connect by address and sign in, until the full iPhone screens land.
struct PhoneWelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var signIn = SignInModel()

    var body: some View {
        NavigationStack {
            Form {
                if self.signIn.probe == nil {
                    Section("Server") {
                        TextField("attic.example.com", text: self.$signIn.addressText)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                        Button("Continue") { Task { _ = await self.signIn.connectToTypedAddress() } }
                    }
                } else {
                    Section(self.signIn.probe?.info.name ?? "") {
                        if self.signIn.inviteCode == nil {
                            TextField("Username", text: self.$signIn.username)
                                .textContentType(.username)
                                .textInputAutocapitalization(.never)
                        }
                        SecureField("Password", text: self.$signIn.password)
                        if self.signIn.needsTwoFactor {
                            TextField("Two-factor code", text: self.$signIn.twoFactorCode)
                                .textContentType(.oneTimeCode)
                        }
                        Button("Sign In") {
                            Task {
                                if let client = await self.signIn.signIn() { await self.model.signedIn(client) }
                            }
                        }
                        .disabled(!self.signIn.canSignIn)
                    }
                }
                if let error = self.signIn.error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .navigationTitle("Attic")
        }
    }
}
