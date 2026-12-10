import SwiftUI
import SwiftData
import EJCore

@main
struct EuroJackpotIntelligenceApp: App {
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(L10n.languageKey) private var language = "system"
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("faceIDEnabled") private var faceIDEnabled = false
    @AppStorage("autoSync") private var autoSync = true
    @State private var locked = UserDefaults.standard.bool(forKey: "faceIDEnabled")

    init() {
        // Rejestracja zadań w tle musi nastąpić przed zakończeniem uruchamiania aplikacji.
        BackgroundJobs.register { kind, task in AppModel.handleBackground(kind: kind, task: task) }
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootView()
                    .environment(model)
                    .environment(\.locale, L10n.locale)
                    .id(language) // przebudowa widoków po zmianie języka
                    .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
                    .blur(radius: locked ? 20 : 0)
                if locked {
                    LockView { locked = false }
                }
            }
            .tint(Theme.gold)
            .task {
                await model.bootstrap()
                if autoSync { await model.sync(trigger: "uruchomienie aplikacji") }
            }
        }
        .modelContainer(model.container)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                if faceIDEnabled { locked = true }
                BackgroundJobs.scheduleRefresh(nextDraw: DrawSchedule.nextDraw())
                BackgroundJobs.scheduleLearning()
            case .active:
                if autoSync, let last = model.lastSync, Date().timeIntervalSince(last) > 3600 {
                    Task { await model.sync(trigger: "powrót do aplikacji") }
                }
            default: break
            }
        }
    }
}

struct LockView: View {
    let onUnlock: () -> Void
    @State private var failed = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.shield").font(.system(size: 56)).foregroundStyle(Theme.gold)
            Text("EuroJackpot Intelligence").font(.title2.bold())
            Button {
                Task { if await BiometricAuth.authenticate() { onUnlock() } else { failed = true } }
            } label: {
                Label(L("lock.unlock", BiometricAuth.biometryName), systemImage: "faceid").frame(maxWidth: 260)
            }
            .buttonStyle(.borderedProminent)
            if failed { Text(L("lock.failed")).font(.footnote).foregroundStyle(.red) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
        .task { if await BiometricAuth.authenticate() { onUnlock() } }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            ForEach(AppTab.allCases) { tab in
                NavigationStack { view(for: tab) }
                    .tabItem { Label(tab.title, systemImage: tab.icon) }
                    .tag(tab)
                    .accessibilityIdentifier("tab-\(tab.rawValue)")
            }
        }
    }

    @ViewBuilder
    private func view(for tab: AppTab) -> some View {
        switch tab {
        case .dashboard: DashboardView()
        case .analysis: AnalysisView()
        case .generator: GeneratorView()
        case .backtest: BacktestView()
        case .models: ModelsView()
        case .learning: LearningCenterView()
        case .history: HistoryView()
        case .mySets: MySetsView()
        case .budget: BudgetView()
        case .settings: SettingsView()
        }
    }
}
