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
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(probe.info.name).font(.headline)
                                        Text("\(probe.url.host() ?? "") · Attic \(probe.info.version)")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                                }
                                .padding()
                                .background(.background.secondary, in: .rect(cornerRadius: 14))
                            }
                            .buttonStyle(.plain)
                        }
                    }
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
                    Button("Enter Server Address") { self.enteringAddress = true }
                        .controlSize(.large)
                }
            }
            .padding(24)
            .navigationDestination(for: Step.self) { _ in
                PhoneSignInView(signIn: self.signIn)
            }
            .task { await self.discovery.search() }
            .alert("Server Address", isPresented: self.$enteringAddress) {
                TextField("attic.example.com", text: self.$signIn.addressText)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                Button("Cancel", role: .cancel) {}
                Button("Continue") { self.connectToTyped() }
            } message: {
                Text("The address your Attic's owner gave you, or an invite link.")
            }
            .alert("Can't Connect", isPresented: Binding(get: { self.signIn.error != nil && self.path.isEmpty }, set: { if !$0 { self.signIn.error = nil } })) {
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
                guard InviteLink(url: url) != nil else { return }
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
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused(self.$focus, equals: .username)
                    }
                    SecureField(self.signIn.inviteCode == nil ? "Password" : "Choose a password", text: self.$signIn.password)
                        .textContentType(self.signIn.inviteCode == nil ? .password : .newPassword)
                        .focused(self.$focus, equals: .password)
                }
                if self.signIn.needsTwoFactor {
                    TextField("Two-factor code", text: self.$signIn.twoFactorCode)
                        .textContentType(.oneTimeCode)
                        .keyboardType(.numberPad)
                        .focused(self.$focus, equals: .code)
                }
            } header: {
                Text("Account")
            } footer: {
                if let pending = self.signIn.pendingProvider {
                    Text("Signed in with \(pending.name). Enter the six-digit code from your authenticator app to finish.")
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
            } else if self.signIn.offersApple || self.signIn.offersGoogle {
                Section {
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
                    Text(self.signIn.offersGoogle
                        ? "Works once you've connected Google or Apple in Account."
                        : "Works once you've connected Apple in Account.")
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
                .disabled(self.signIn.isWorking)
            }
            if let error = self.signIn.error {
                Text(error).foregroundStyle(.red)
            }
        }
        .navigationTitle("Sign In")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Continue", action: self.submit)
                    .disabled(!self.signIn.canSignIn || self.signIn.isWorking)
            }
        }
        .onSubmit(self.submit)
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
                if let text = code.payloadStringValue, URL(string: text).flatMap(InviteLink.init(url:)) != nil || text.contains(".") {
                    self.done = true
                    scanner.stopScanning()
                    self.onFound(text)
                    return
                }
            }
        }
    }
}
