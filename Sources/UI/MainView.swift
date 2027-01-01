import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(SidebarPage.allCases, selection: Binding(get: { model.page }, set: { if let page = $0 { model.page = page } })) { page in
                Label(LocalizedStringKey(page.rawValue), systemImage: page.symbol).tag(page)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            switch model.page {
            case .history: HistoryView()
            case .models: ModelsView()
            case .dictionary: DictionaryView()
            case .settings: SettingsView()
            }
        }
        .frame(minWidth: 720, minHeight: 480)
        .sheet(isPresented: Binding(get: { !settings.finishedSetup }, set: { settings.finishedSetup = !$0 })) {
            SetupView().interactiveDismissDisabled()
        }
        .onAppear {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
        }
        // With its window closed, the app lives only in the menu bar.
        .onDisappear { NSApp.setActivationPolicy(.accessory) }
    }
}
