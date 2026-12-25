import SimpleCommon
import SwiftUI

struct PageSettingsSection: View {
    @Environment(\.pageLayout) private var layout
    @Environment(\.pageTabLimit) private var tabLimit

    var body: some View {
        SimplePageSettingsSection(layout: layout.shared, tabLimit: tabLimit) { page in
            NavigationLink(value: page) {
                SimpleIconLabel(image: page.tabImage, text: page.title)
            }
            .accessibilityIdentifier("\(page.pageID)-settings-link")
        } footer: { _, editing in
            if editing {
                if tabLimit >= ScreenId.allPages.count {
                    Text("All pages fit in the tab bar.")
                } else {
                    Text("Show up to \(tabLimit) tabs to keep More out of the tab bar.")
                }
            }
        }
        .pageSettingsEditButtonHidden()
    }
}

struct PageSettings: View {
    let page: ScreenId
    @Environment(\.pageLayout) private var layout
    @Environment(\.selectedScreen) private var selectedScreen
    @Environment(\.pageNavigation) private var navigation
    @AppStorage(HostOnboardingPreferences.showFullKey) private var showFullHostOnboarding = false

    var body: some View {
        List {
            SimplePageTabVisibilitySection(page, layout: layout.shared) { Text($0.title) }
                .accessibilityIdentifier("show-page-\(page.pageID)")
            if ScreenId.featurePages.contains(page) {
                Section {
                    SimplePageGridVisibilityToggle(page, layout: layout.shared)
                        .accessibilityIdentifier("show-grid-page-\(page.pageID)")
                }
            }

            if page == .host {
                Section {
                    NavigationLink(value: PageRoute.hostSectionOrder) {
                        SimpleIconLabel(systemImage: "wrench.and.screwdriver", text: "Tools")
                    }
                    .accessibilityIdentifier("host-tools-settings")
                    NavigationLink(value: PageRoute.scheduledQueries) {
                        SimpleIconLabel(systemImage: "calendar.badge.clock", text: "Scheduled Queries")
                    }
                    .accessibilityIdentifier("host-schedules-settings")
                }
                Section {
                    Button {
                        let defaults = UserDefaults.standard
                        defaults.set(false, forKey: HostOnboardingPreferences.completedKey)
                        defaults.set(false, forKey: HostOnboardingPreferences.dismissedKey)
                        defaults.set(defaults.integer(forKey: HostOnboardingPreferences.replayKey) + 1,
                                     forKey: HostOnboardingPreferences.replayKey)
                        showFullHostOnboarding = true
                        if layout.wrappedValue.isVisible(.host) {
                            selectedScreen.wrappedValue = .host
                        } else {
                            navigation?.open(.host)
                        }
                    } label: {
                        SimpleIconLabel(systemImage: "arrow.counterclockwise.circle", text: "Show Onboarding Again")
                    }
                    .accessibilityIdentifier("host-show-onboarding")
                } header: {
                    Text("Onboarding")
                } footer: {
                    Text("Revisit the full introduction, the free example, and tool choices on Host.")
                }
            }
        }
        .navigationTitle(page == .settings ? "Settings Tab" : page.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
