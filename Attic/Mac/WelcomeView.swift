import AtticAPI
import AtticKit
import AtticUI
import HouseKit
import SwiftUI

/// First run on a Mac: pick the server, sign in, allow the local network, add Attic to Finder.
struct WelcomeView: View {
    enum Step {
        case connect
        case signIn
        case network
        case finder
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var step: Step = .connect
    @State private var signIn = SignInModel()

    var body: some View {
        Group {
            switch self.step {
            case .connect:
                ConnectView(signIn: self.signIn) { self.step = .signIn }
            case .signIn:
                SignInView(signIn: self.signIn) {
                    self.step = .connect
                } onSignedIn: { client in
                    await self.model.signedIn(client)
                    self.step = .network
                }
            case .network:
                NetworkAccessView {
                    self.step = .signIn
                } onContinue: {
                    self.step = .finder
                }
            case .finder:
                FinderSetupView {
                    self.step = .network
                } onFinish: {
                    self.dismissWindow(id: WindowID.welcome)
                }
            }
        }
        .frame(width: 520)
        .padding(28)
        .onAppear {
            if self.model.phase == .signedIn { self.step = .finder }
        }
        .onOpenURL { url in
            // attic://join?server=…&code=… from an invite. (attic://auth goes to the browser sheet.)
            guard InviteLink(url: url) != nil else { return }
            self.signIn.addressText = url.absoluteString
            Task {
                if await self.signIn.connectToTypedAddress() { self.step = .signIn }
            }
        }
    }
}

/// "Welcome to Attic": servers on this network, or an address.
struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @Bindable var signIn: SignInModel
    var onContinue: () -> Void
    @State private var discovery = ServerDiscovery()
    @State private var selection: UUID?
    @State private var typingAddress = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Image(.atticMark)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 48)
                    .padding(.bottom, 6)
                    .accessibilityHidden(true)
                Text("Welcome to Attic")
                    .font(.largeTitle.bold())
                Text("Choose your server to keep your files in Finder and share them with a link.")
                    .foregroundStyle(.secondary)
                if let reason = self.model.signedOutReason {
                    Label(reason, systemImage: "person.crop.circle.badge.exclamationmark")
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.background.secondary, in: .rect(cornerRadius: 8))
                        .padding(.top, 6)
                }
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 0) {
                    if self.discovery.found.isEmpty {
                        HStack(spacing: 8) {
                            if self.discovery.isSearching { ProgressView().controlSize(.small) }
                            Text(self.discovery.isSearching ? "Looking on this network…" : "No Attic found on this network.")
                                .foregroundStyle(.secondary)
                        }
                        .padding(10)
                    }
                    ForEach(self.discovery.found, id: \.info.serverID) { probe in
                        Button {
                            self.selection = probe.info.serverID
                            self.typingAddress = false
                            self.signIn.connect(to: probe)
                        } label: {
                            ServerRow(probe: probe, isSelected: self.selection == probe.info.serverID)
                        }
                        .buttonStyle(.plain)
                    }
                    Divider().padding(.vertical, 4)
                    Button {
                        self.selection = nil
                        self.typingAddress = true
                    } label: {
                        Label("Connect to Another Server…", systemImage: "plus")
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    if self.typingAddress {
                        TextField("Enter an address like attic.example.com", text: self.$signIn.addressText)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { self.continueTapped() }
                            .padding([.horizontal, .bottom], 8)
                    }
                }
            } label: {
                Text("On This Network")
            }

            if let error = self.signIn.error {
                Text(error).foregroundStyle(.red).font(.callout)
            }

            HStack {
                Spacer()
                Button("Continue", action: self.continueTapped)
                    .keyboardShortcut(.defaultAction)
                    .disabled(self.selection == nil && self.signIn.addressText.isEmpty || self.signIn.isWorking)
            }
        }
        .task { await self.discovery.search() }
    }

    private func continueTapped() {
        if self.selection != nil, self.signIn.probe != nil {
            self.onContinue()
            return
        }
        Task {
            if await self.signIn.connectToTypedAddress() { self.onContinue() }
        }
    }
}

struct ServerRow: View {
    let probe: ServerProbe
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "externaldrive.connected.to.line.below")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(self.probe.info.name).font(.headline)
                Text("\(self.probe.url.host() ?? "") · Attic \(self.probe.info.version)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if self.isSelected {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
            }
        }
        .padding(8)
        .background(self.isSelected ? Color.accentColor.opacity(0.12) : .clear, in: .rect(cornerRadius: 8))
        .contentShape(.rect)
    }
}
