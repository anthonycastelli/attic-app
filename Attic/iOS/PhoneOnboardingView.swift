import HouseKit
import SwiftUI

/// The first-run flow, built on HouseKit's `OnboardingFlow` like the other apps.
///
/// Shown once, before signing in, over the welcome screen. It says what Attic is and
/// what it does before asking for a server address, which is otherwise the first thing
/// someone new is asked and the one they're least ready for. Skippable: someone whose
/// family member set it all up and handed them a QR code doesn't need the tour.
struct PhoneOnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(OnboardingState.key) private var hasCompletedOnboarding = false

    /// Continue, Skip and the dots are HouseKit's words; the last page is Attic's.
    private static let labels = OnboardingLabels(finishTitle: "Get Started", allowsSkipping: true)

    var body: some View {
        OnboardingFlow(labels: Self.labels) { _ in
            self.hasCompletedOnboarding = true
            self.dismiss()
        } pages: {
            OnboardingPage(
                "Welcome to Attic",
                message: "Your family's files, kept on a computer you own at home, and there on your iPhone wherever you are.",
            ) {
                OnboardingArtworkFrame {
                    Image(.atticMark)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 120)
                        .accessibilityHidden(true)
                }
            }
            .onboardingPageID("welcome")

            OnboardingPage(
                "Right in the Files App",
                message: "Attic sits next to iCloud Drive in Files, so any app can open and save to it. Files download when you open them.",
            ) {
                OnboardingHeroSymbol("folder")
            }
            .onboardingPageID("files")

            OnboardingPage(
                "Share With a Link",
                message: "Send anyone a link to a file or folder. Give it an expiry date or a password, or let people view without downloading.",
            ) {
                OnboardingHeroSymbol("link")
            } accessory: {
                Callout("Links can be turned off at any time, from the app or the web.")
            }
            .onboardingPageID("links")

            OnboardingPage(
                "Yours, at Home",
                message: "Everything stays on your own server as ordinary files and folders. Each person in the family has their own space, and shared folders for the rest.",
            ) {
                OnboardingHeroSymbol("house")
            }
            .onboardingPageID("home")
        }
        .tint(.accentColor)
    }
}

enum OnboardingState {
    static let key = "hasCompletedOnboarding"
}

#Preview {
    PhoneOnboardingView()
}
