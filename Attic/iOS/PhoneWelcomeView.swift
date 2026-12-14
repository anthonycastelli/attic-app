import AtticAPI
import AtticKit
import AuthenticationServices
import SwiftUI
import VisionKit

/// "Your family's files, on your own server": servers found nearby, an address field and
/// the sign-in code scanner.
struct PhoneWelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var discovery = ServerDiscovery()
    @State private var signIn = SignInModel()
    @State private var path: [Step] = []
    @State private var enteringAddress = false
    @State private var scanning = false

    enum Step: Hashable { case signIn }

    var body: some View {
        NavigationStack(path: self.$path) {
            VStack(spacing: 24) {
                Spacer()
                VStack(spacing: 10) {
                    Image(.atticMark)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 72)
                        .accessibilityHidden(true)
                    Text("Attic").font(.largeTitle.bold())
                    Text("Your family's files, on your own server.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if let reason = self.model.signedOutReason {
                        Label(reason, systemImage: "person.crop.circle.badge.exclamationmark")
                            .font(.callout)
                            .padding(12)
                            .background(.background.secondary, in: .rect(cornerRadius: 12))
                            .padding(.top, 8)
                    }
                }
                Spacer()
                if !self.discovery.found.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Found on this network").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(self.discovery.found, id: \.url) { probe in
                            Button {
                                self.signIn.connect(to: probe)
                                self.path = [.signIn]
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "externaldrive.connected.to.line.below")
                                        .font(.title2)
                                        .foregroundStyle(.tint)
                                        .frame(width: 32)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading) {
                                        Text(probe.info.name).font(.headline)
                                        Text("\(probe.url.host() ?? "") · Attic \(probe.info.version)")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                        .accessibilityHidden(true)
                                }
                                .padding()
                                .background(.background.secondary, in: .rect(cornerRadius: 16))
                                .contentShape(.rect(cornerRadius: 16))
                            }
                            .buttonStyle(.plain)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        }
                    }
                    .animation(.spring(duration: 0.35, bounce: 0), value: self.discovery.found.map(\.info.serverID))
                } else if self.discovery.isSearching {
                    ProgressView("Looking for Attic on this network…")
                }
                VStack(spacing: 10) {
                    if DataScannerViewController.isSupported {
                        Button {
                            self.scanning = true
                        } label: {
                            Label("Scan Sign-In Code", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                    Button("Connect to Server…") {
                        self.signIn.error = nil
                        self.enteringAddress = true
                    }
                    .controlSize(.large)
                }
            }
            .padding(24)
            .navigationDestination(for: Step.self) { _ in
                PhoneSignInView(signIn: self.signIn)
            }
            .task { await self.discovery.search() }
            .sheet(isPresented: self.$enteringAddress) {
                ServerAddressSheet(signIn: self.signIn) {
                    self.enteringAddress = false
                    self.path = [.signIn]
                }
            }
            .alert("Can't Connect", isPresented: Binding(get: { self.signIn.error != nil && self.path.isEmpty && !self.enteringAddress }, set: { if !$0 { self.signIn.error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(self.signIn.error ?? "")
            }
            .sheet(isPresented: self.$scanning) {
                CodeScanner { text in
                    self.scanning = false
                    self.signIn.addressText = text
                    self.connectToTyped()
                }
                .ignoresSafeArea()
            }
            .onOpenURL { url in
                guard ServerDiscovery.invite(from: url.absoluteString) != nil else { return }
                self.signIn.addressText = url.absoluteString
                self.connectToTyped()
            }
        }
    }

    private func connectToTyped() {
        Task {
            if await self.signIn.connectToTypedAddress() { self.path = [.signIn] }
        }
    }
}

/// "Sign In": the server, then username and password, then the two-factor code.
struct PhoneSignInView: View {
    @Environment(AppModel.self) private var model
    @Bindable var signIn: SignInModel
    @FocusState private var focus: Field?
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    enum Field { case username, password, code }

    /// Redeeming an invite: a new account, so a new password and no username.
    private var isJoining: Bool { self.signIn.inviteCode != nil }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text(self.signIn.probe?.info.name ?? "").font(.headline)
                    Label(self.signIn.certificateNote ?? "\(self.signIn.serverHost) · verified", systemImage: self.signIn.isEncrypted ? "checkmark.seal.fill" : self.signIn.certificateSymbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                if self.signIn.pendingProvider == nil {
                    if self.signIn.inviteCode == nil {
                        TextField("Username", text: self.$signIn.username)
                            .textContentType(.username)
                            .submitLabel(.next)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused(self.$focus, equals: .username)
                    }
                    SecureField(self.isJoining ? "Choose a password" : "Password", text: self.$signIn.password)
                        .textContentType(self.isJoining ? .newPassword : .password)
                        .submitLabel(self.isJoining ? .join : .go)
                        .focused(self.$focus, equals: .password)
                }
                if self.signIn.needsTwoFactor {
                    TextField("Two-factor code", text: self.$signIn.twoFactorCode)
                        .textContentType(.oneTimeCode)
                        .keyboardType(.numberPad)
                        .focused(self.$focus, equals: .code)
                }
            } header: {
                Text(self.isJoining ? "New Account" : "Account")
            } footer: {
                if let pending = self.signIn.pendingProvider {
                    Text("Signed in with \(pending.name). Enter the six-digit code from your authenticator app to finish.")
                } else if self.isJoining {
                    Text("You were invited to \(self.signIn.serverName). Choose a password for your account; it goes only to your server.")
                } else {
                    Text(self.signIn.needsTwoFactor
                        ? "Enter the six-digit code from your authenticator app."
                        : "You'll confirm with your two-factor code next, if you set one up. Your password goes only to your server.")
                }
            }
            if self.signIn.pendingProvider != nil {
                Section {
                    Button("Use Password Instead") { self.signIn.cancelProvider() }
                }
            } else if self.signIn.offersOtherWays {
                Section {
                    if self.signIn.offersPasskey {
                        PasskeySignInButton(height: 44) {
                            Task { await self.finish(self.signIn.signInWithPasskey(using: self.webAuthenticationSession)) }
                        }
                    }
                    if self.signIn.offersApple {
                        AppleSignInButton(height: 44, onRequest: self.signIn.prepareApple) { result in
                            Task { await self.finish(self.signIn.completeApple(result)) }
                        }
                    }
                    if self.signIn.offersGoogle {
                        GoogleSignInButton(height: 44) {
                            Task { await self.finish(self.signIn.signInWithGoogle(using: self.webAuthenticationSession)) }
                        }
                    }
                } footer: {
                    Text(self.signIn.offersPasskey
                        ? "Add a passkey, or connect Google or Apple, in Account on the web first. A passkey skips the two-factor code."
                        : self.signIn.offersGoogle
                        ? "Works once you've connected Google or Apple in Account."
                        : "Works once you've connected Apple in Account.")
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
                .disabled(self.signIn.isWorking)
            }
            if let error = self.signIn.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            }
        }
        .navigationTitle(self.isJoining ? "Join" : "Sign In")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if self.signIn.isWorking {
                    ProgressView()
                } else {
                    Button(self.isJoining ? "Join" : "Sign In", action: self.submit)
                        .disabled(!self.signIn.canSignIn)
                }
            }
        }
        // Return moves from Username to Password, and submits from the last field.
        .onSubmit {
            if self.focus == .username {
                self.focus = .password
            } else {
                self.submit()
            }
        }
        .onAppear { self.focus = self.signIn.inviteCode == nil ? .username : .password }
        .onChange(of: self.signIn.needsTwoFactor) { _, needs in if needs { self.focus = .code } }
    }

    private func submit() {
        Task { await self.finish(self.signIn.signIn()) }
    }

    private func finish(_ client: AtticClient?) async {
        if let client { await self.model.signedIn(client) }
    }
}

/// "Connect to Server": an address or an invite link, as in Files' own Connect to Server.
/// A sheet rather than an alert, so there's room for Paste, the progress and the error.
struct ServerAddressSheet: View {
    @Bindable var signIn: SignInModel
    let onConnected: () -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("attic.example.com", text: self.$signIn.addressText)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused(self.$focused)
                        .onSubmit(self.connect)
                    PasteButton(payloadType: String.self) { strings in
                        guard let text = strings.first else { return }
                        self.signIn.addressText = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        self.connect()
                    }
                    .labelStyle(.titleAndIcon)
                } header: {
                    Text("Server Address")
                } footer: {
                    if let error = self.signIn.error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    } else if ServerDiscovery.invite(from: self.signIn.addressText) != nil {
                        Label("Invite link. You'll choose a password next.", systemImage: "envelope.open")
                    } else {
                        Text("The address your Attic's owner gave you, or the invite link they sent, such as attic.example.com/join/ABCD-EFGH.")
                    }
                }
            }
            .navigationTitle("Connect to Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { self.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if self.signIn.isWorking {
                        ProgressView()
                    } else {
                        Button("Connect", systemImage: "checkmark", action: self.connect)
                            .disabled(self.signIn.addressText.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .onAppear { self.focused = true }
        }
        .presentationDetents([.medium])
    }

    private func connect() {
        Task {
            if await self.signIn.connectToTypedAddress() { self.onConnected() }
        }
    }
}

/// Reads the QR code on the admin's invite (or the web's "Add a device" screen).
struct CodeScanner: UIViewControllerRepresentable {
    let onFound: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_: DataScannerViewController, context _: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFound: self.onFound) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFound: (String) -> Void
        private var done = false

        init(onFound: @escaping (String) -> Void) { self.onFound = onFound }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems _: [RecognizedItem]) {
            guard !self.done else { return }
            for case let .barcode(code) in items {
                if let text = code.payloadStringValue, ServerDiscovery.invite(from: text) != nil || text.contains(".") {
                    self.done = true
                    scanner.stopScanning()
                    self.onFound(text)
                    return
                }
            }
        }
    }
}

#if DEBUG
    #Preview("Welcome") {
        PhoneWelcomeView()
            .environment(PreviewData.signedOut)
    }

    #Preview("Sign in") {
        NavigationStack {
            PhoneSignInView(signIn: PreviewData.signIn)
        }
        .environment(PreviewData.signedOut)
    }

    #Preview("Server address") {
        ServerAddressSheet(signIn: SignInModel(), onConnected: {})
    }
#endif
