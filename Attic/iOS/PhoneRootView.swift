import AtticKit
import HouseKit
import SwiftUI

/// The iPhone app: welcome and sign-in, a one-time setup, then four tabs.
struct PhoneRootView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("phone.didFinishSetup") private var didFinishSetup = false
    @AppStorage(OnboardingState.key) private var hasCompletedOnboarding = false
    @State private var isShowingOnboarding = false

    var body: some View {
        Group {
            switch self.model.phase {
            case .signedOut:
                PhoneWelcomeView()
            case .signedIn where !self.didFinishSetup:
                PhoneSetupView { self.didFinishSetup = true }
            case .signedIn:
                PhoneTabsView()
            }
        }
        .onChange(of: self.model.phase) { _, phase in
            if phase == .signedOut { self.didFinishSetup = false }
        }
        .onAppear(perform: self.decideOnboarding)
        .sheet(isPresented: self.$isShowingOnboarding) {
            PhoneOnboardingView()
                .onboardingSheetSizing()
                .interactiveDismissDisabled()
        }
        // Release notes are for someone who already uses Attic: anyone signed in when the
        // app opens. Signing in for the first time counts this version's notes as seen.
        .whatsNewSheet(AtticWhatsNew.releases, isEligible: self.isEligibleForWhatsNew)
    }

    private var isEligibleForWhatsNew: Bool {
        #if DEBUG
            if CommandLine.arguments.contains("-skipOnboarding") { return false }
        #endif
        return self.model.phase == .signedIn
    }

    /// The tour is for someone new: signed out and never shown it. Someone updating from
    /// a version without it is already signed in, and doesn't need it.
    private func decideOnboarding() {
        #if DEBUG
            // Re-open the first-run flow on an install that has seen it, to audit or
            // screenshot it again; or keep it away for a UI test.
            if CommandLine.arguments.contains("-showOnboarding") {
                self.isShowingOnboarding = true
                return
            }
            if CommandLine.arguments.contains("-skipOnboarding") { return }
        #endif
        if self.model.phase == .signedIn {
            self.hasCompletedOnboarding = true
        } else {
            self.isShowingOnboarding = !self.hasCompletedOnboarding
        }
    }
}

struct PhoneTabsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = PhoneTab.files
    @State private var activity = ServerActivity()
    @State private var alerts = ActivityAlerts.shared
    @State private var updates = UpdateNotices.shared

    var body: some View {
        TabView(selection: self.$tab) {
            Tab("Files", systemImage: "folder", value: .files) { FilesTab() }
            Tab("Shared", systemImage: "person.2", value: .shared) { SharedTab() }
            Tab("Activity", systemImage: "clock", value: .activity) { ActivityTab() }
                .badge(self.activity.unreadCount)
            Tab("Account", systemImage: "person.crop.circle", value: .account) { AccountTab() }
                // A new version of Attic, for the app or the server, marks Account.
                .badge(self.updates.appUpdate != nil || self.updates.serverUpdate != nil ? 1 : 0)
            // The search role: iOS draws it as its own glass button at the end of the
            // tab bar, apart from the others, and it slides open into the field.
            Tab(value: .search, role: .search) { SearchTab() }
        }
        // Choosing Search opens the field, rather than an empty page under a field
        // that still has to be tapped.
        .tabViewSearchActivation(.searchTabSelection)
        .environment(self.activity)
        // Opening an Activity notification lands on the Activity tab.
        .onChange(of: self.alerts.wantsActivity, initial: true) { _, wants in
            guard wants else { return }
            self.tab = .activity
            self.alerts.wantsActivity = false
        }
        // Checks for news each time Attic comes to the front.
        .task(id: self.scenePhase) {
            guard self.scenePhase == .active else { return }
            await UpdateNotices.shared.check(account: self.model.account)
            guard self.model.account?.supports(.notifications) == true else { return }
            await self.activity.load(self.model.client)
        }
    }
}

enum PhoneTab: Hashable {
    case files, shared, activity, account, search
}

/// Search: the whole Attic by name, from the button at the end of the tab bar.
struct SearchTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            if let root = self.model.account?.rootItemID {
                FolderView(folderID: root, title: String(localized: "Search"), isSearch: true)
            } else {
                ContentUnavailableView("No Attic Folder", systemImage: "folder.badge.questionmark",
                                       description: Text("Your account has no top folder yet."))
            }
        }
    }
}

#if DEBUG
    #Preview("Signed in") {
        PhoneRootView()
            .environment(PreviewData.model)
    }

    #Preview("Signed out") {
        PhoneRootView()
            .environment(PreviewData.signedOut)
    }

    #Preview("Tabs") {
        PhoneTabsView()
            .environment(PreviewData.model)
    }

    #Preview("Search") {
        SearchTab()
            .environment(PreviewData.model)
    }
#endif
