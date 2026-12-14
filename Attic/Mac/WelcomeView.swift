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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Which way the last step went, so the next one slides in from that side.
    @State private var goingBack = false
    @State private var step: Step
    @State private var signIn: SignInModel

    init(step: Step = .connect, signIn: SignInModel = SignInModel()) {
        self._step = State(initialValue: step)
        self._signIn = State(initialValue: signIn)
    }

    var body: some View {
        ZStack {
            switch self.step {
            case .connect:
                ConnectView(signIn: self.signIn) { self.go(to: .signIn) }
                    .transition(self.transition)
            case .signIn:
                SignInView(signIn: self.signIn) {
                    self.go(to: .connect, back: true)
                } onSignedIn: { client in
                    await self.model.signedIn(client)
                    self.go(to: .network)
                }
                .transition(self.transition)
            case .network:
                NetworkAccessView {
                    self.go(to: .signIn, back: true)
                } onContinue: {
                    self.go(to: .finder)
                }
                .transition(self.transition)
            case .finder:
                FinderSetupView {
                    self.go(to: .network, back: true)
                } onFinish: {
                    self.dismissWindow(id: WindowID.welcome)
                }
                .transition(self.transition)
            }
        }
        .frame(width: 520)
        .padding(28)
        .onAppear {
            if self.model.phase == .signedIn { self.step = .finder }
        }
        .onOpenURL { url in
            // attic://join?server=…&code=… from an invite. (attic://auth goes to the browser sheet.)
            guard ServerDiscovery.invite(from: url.absoluteString) != nil else { return }
            self.signIn.addressText = url.absoluteString
            Task {
                if await self.signIn.connectToTypedAddress() { self.go(to: .signIn) }
            }
        }
    }

    /// Continue slides the next step in from the trailing edge, Back from the leading one,
    /// like the system's setup assistants. With Reduce Motion it's a plain cross-fade.
    private var transition: AnyTransition {
        if self.reduceMotion { return .opacity }
        let edge: Edge = self.goingBack ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: edge).combined(with: .opacity),
            removal: .move(edge: edge == .leading ? .trailing : .leading).combined(with: .opacity),
        )
    }

    private func go(to step: Step, back: Bool = false) {
        self.goingBack = back
        withAnimation(.spring(duration: 0.35, bounce: 0)) { self.step = step }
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
    @FocusState private var addressFocused: Bool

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
                        .buttonStyle(HoverRowButtonStyle())
                        .transition(.opacity)
                    }
                    Divider().padding(.vertical, 4)
                    Button {
                        self.selection = nil
                        withAnimation(.spring(duration: 0.3, bounce: 0)) { self.typingAddress = true }
                        // Once the field is on screen.
                        Task { self.addressFocused = true }
                    } label: {
                        Label("Connect to Another Server or Invite Link", systemImage: "plus")
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .buttonStyle(HoverRowButtonStyle())
                    if self.typingAddress {
                        TextField("Address or invite link", text: self.$signIn.addressText,
                                  prompt: Text("attic.example.com, or an invite link"))
                            .textFieldStyle(.roundedBorder)
                            .labelsHidden()
                            .focused(self.$addressFocused)
                            .onSubmit { self.continueTapped() }
                            .padding([.horizontal, .bottom], 8)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .animation(.spring(duration: 0.35, bounce: 0), value: self.discovery.found.map(\.info.serverID))
            } label: {
                Text("On This Network")
            }

            if let error = self.signIn.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
            } else if self.typingAddress, ServerDiscovery.invite(from: self.signIn.addressText) != nil {
                Label("Invite link. You'll choose a password next.", systemImage: "envelope.open")
                    .foregroundStyle(.secondary)
                    .font(.callout)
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
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(self.isSelected ? .isSelected : [])
    }
}

/// A row-sized plain button with the hover and press tints of a Mac list row.
struct HoverRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverRow(configuration: configuration)
    }

    private struct HoverRow: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            self.configuration.label
                .background(
                    Color.primary.opacity(self.configuration.isPressed ? 0.1 : self.isHovered ? 0.05 : 0),
                    in: .rect(cornerRadius: 8),
                )
                .onHover { self.isHovered = $0 }
                .animation(.easeOut(duration: 0.12), value: self.isHovered)
        }
    }
}

#if DEBUG
    import AtticSampleData

    #Preview("Welcome") {
        WelcomeView()
            .environment(PreviewData.signedOut)
    }

    #Preview("Sign in") {
        WelcomeView(step: .signIn, signIn: PreviewData.signIn)
            .environment(PreviewData.signedOut)
    }

    #Preview("Connect") {
        ConnectView(signIn: SignInModel(), onContinue: {})
            .environment(PreviewData.signedOut)
            .frame(width: 460)
    }

    #Preview("Server row") {
        VStack {
            ServerRow(probe: SampleData.probe, isSelected: true)
            ServerRow(probe: SampleData.probe, isSelected: false)
        }
        .padding()
        .frame(width: 400)
    }

    #Preview("Hover row") {
        Button {} label: {
            Text(verbatim: "Smith Family Attic").frame(maxWidth: .infinity, alignment: .leading).padding(8)
        }
        .buttonStyle(HoverRowButtonStyle())
        .padding()
        .frame(width: 300)
    }
#endif
