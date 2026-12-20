import Foundation
import SwiftUI
import SwiftData
import BackgroundTasks
import EJCore

enum SyncState: Equatable {
    case idle, syncing, success(Int), failed(String), noKey
}

/// Główny model aplikacji (MVVM: wspólny stan i usługi dla ViewModeli ekranów).
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    // Dane
    private(set) var draws: [Draw] = []
    private(set) var learning = LearningState()
    private(set) var conflicts: [(existing: Draw, incoming: Draw)] = []
    private(set) var missingDays: [DrawDay] = []

    // Status
    var syncState: SyncState = .idle
    var lastSync: Date? = UserDefaults.standard.object(forKey: "lastSync") as? Date
    var learningProgress: String?
    var isLearning = false
    var lastError: String?
    var selectedTab: AppTab = .dashboard
    var pendingBackgroundTasks: [String] = []

    let container: ModelContainer
    private let store = LearningStore()
    private let api = LottoAPIClient()
    private var learningTask: Task<LearningState, Never>?

    private init() {
        let schema = Schema([DrawEntity.self, BetEntity.self, WinEntity.self, FavoriteSetEntity.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: ProcessInfo.processInfo.arguments.contains("-uiTesting"))
        do { container = try ModelContainer(for: schema, configurations: config) }
        catch { fatalError("Nie można otworzyć bazy danych: \(error)") }
    }

    var context: ModelContext { container.mainContext }

    // MARK: - Ustawienia

    var apiConfiguration: LottoAPIConfiguration {
        get {
            if let data = UserDefaults.standard.data(forKey: "apiConfig"), let c = try? JSONDecoder().decode(LottoAPIConfiguration.self, from: data) { return c.migrated() }
            return LottoAPIConfiguration()
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "apiConfig") }
    }

    var hasAPIKey: Bool { !(KeychainStore.get(KeychainStore.lottoAPIKey) ?? "").isEmpty }

    // MARK: - Start

    func bootstrap() async {
        reloadDraws()
        learning = await store.load()
        if ProcessInfo.processInfo.arguments.contains("-uiTesting") { loadUITestFixture() }
        await refreshPending()
    }

    func reloadDraws() {
        let fetched = (try? context.fetch(FetchDescriptor<DrawEntity>(sortBy: [SortDescriptor(\.day)]))) ?? []
        draws = fetched.compactMap(\.draw)
        missingDays = DrawMerger.missingDays(in: draws, upTo: DrawDay(date: Date()))
    }

    var latestDraw: Draw? { draws.last }
    var currentEraDraws: [Draw] { draws.filter { $0.ruleSetId == RuleBook.current.id } }

    // MARK: - Synchronizacja (krok 1–3 cyklu: pobranie, weryfikacja, aktualizacja bazy)

    @discardableResult
    func sync(trigger: String, runLearningIfNew: Bool = true) async -> Int {
        guard syncState != .syncing else { return 0 }
        syncState = .syncing
        do {
            // 1) Plik wyników bez klucza (GitHub Pages, archiwum LOTTO Bayern), 2) opcjonalnie API LOTTO z kluczem.
            var fetched: [Draw] = []
            var firstError: Error?
            do { fetched += try await api.fetchFeed(config: apiConfiguration) } catch { firstError = error }
            if hasAPIKey {
                do {
                    fetched += try await api.fetch(config: apiConfiguration, apiKey: KeychainStore.get(KeychainStore.lottoAPIKey),
                                                   knownLatest: draws.last?.day)
                } catch { if fetched.isEmpty { throw error } }
            } else if fetched.isEmpty, let e = firstError { throw e }
            let report = importDraws(fetched)
            lastSync = Date()
            UserDefaults.standard.set(lastSync, forKey: "lastSync")
            syncState = .success(report.inserted.count)
            BackgroundJobs.scheduleRefresh(nextDraw: DrawSchedule.nextDraw())
            if runLearningIfNew && !report.inserted.isEmpty {
                await runLearning(deep: false, trigger: "\(trigger): \(report.inserted.count) nowych losowań", newDraws: report.inserted.count)
            }
            return report.inserted.count
        } catch {
            syncState = .failed(error.localizedDescription)
            return 0
        }
    }

    /// Scala rekordy z bazą (deduplikacja, walidacja, konflikty) i zapisuje w SwiftData.
    @discardableResult
    func importDraws(_ incoming: [Draw]) -> MergeReport {
        let report = DrawMerger.merge(existing: draws, incoming: incoming)
        for d in report.inserted { context.insert(DrawEntity(d)) }
        if !report.updated.isEmpty {
            let existing = (try? context.fetch(FetchDescriptor<DrawEntity>())) ?? []
            let map = Dictionary(existing.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
            for d in report.updated { map[d.day.iso]?.update(from: d) }
        }
        try? context.save()
        conflicts = report.conflicts
        reloadDraws()
        return report
    }

    func deleteDraw(_ d: Draw) {
        let day = d.day.iso
        try? context.delete(model: DrawEntity.self, where: #Predicate { $0.day == day })
        try? context.save()
        reloadDraws()
    }

    // MARK: - Uczenie (kroki 4–10)

    func runLearning(deep: Bool, trigger: String, newDraws: Int = 0) async {
        guard !isLearning, draws.count >= 30 else { return }
        isLearning = true
        learningProgress = L("learning.starting")
        let snapshot = learning
        let data = draws
        let config = deep ? LearningEngineConfig.deepAnalysis : LearningEngineConfig()
        let task = Task.detached(priority: deep ? .userInitiated : .utility) { () -> LearningState in
            LearningEngine.runCycle(state: snapshot, draws: data, newDrawCount: newDraws, config: config, trigger: trigger) { step in
                Task { @MainActor in AppModel.shared.learningProgress = step }
            }
        }
        learningTask = task
        let result = await task.value
        learningTask = nil
        if task.isCancelled {
            learning.decisionLog.append(DecisionLogEntry(kind: .warning, message: "Cykl uczenia przerwany (\(trigger)) – wyniki częściowe odrzucone."))
        } else {
            learning = result
        }
        do { try await store.save(learning) } catch { lastError = error.localizedDescription }
        isLearning = false
        learningProgress = nil
        BackgroundJobs.scheduleLearning()
        await refreshPending()
    }

    func cancelLearning() { learningTask?.cancel() }

    func updateLearning(_ mutate: (inout LearningState) -> Void) {
        mutate(&learning)
        let s = learning
        Task { try? await store.save(s) }
    }

    func setModelEnabled(_ id: String, _ enabled: Bool) {
        updateLearning { $0.registry.setEnabled(id, enabled) }
    }

    /// Zmiana parametrów = nowa wersja (challenger) – stara konfiguracja pozostaje nienaruszona.
    func createVersion(from base: ModelVersion, params: [String: Double]) -> ModelVersion? {
        var created: ModelVersion?
        updateLearning { s in
            let cfg = ModelConfig(family: base.family, params: params, members: base.config.members)
            guard cfg != base.config else { return }
            let v = s.registry.register(config: cfg, parentId: base.id, origin: "edycja użytkownika", status: .challenger)
            s.decisionLog.append(DecisionLogEntry(kind: .training, message: "Utworzono \(v.label) z \(base.label) (edycja parametrów). Wymaga niezależnej walidacji przed promocją."))
            created = v
        }
        return created
    }

    func recordBacktest(_ report: BacktestReport) {
        updateLearning { s in
            s.lastBacktest = report
            s.decisionLog.append(DecisionLogEntry(kind: .evaluation, message: "Ręczny backtest: " + report.verdict))
        }
    }

    /// Prognozy (z rejestru) na najbliższe losowanie dla mistrza.
    var upcomingChampionPredictions: [PredictionRecord] {
        let champ = learning.registry.champion.id
        let target = DrawDay(date: DrawSchedule.nextDraw(), timeZone: DrawSchedule.timeZone)
        return learning.ledger.filter { $0.modelVersionId == champ && $0.targetDay == target }
    }

    /// Zapisuje propozycje użytkownika w łańcuchu prognoz (przed losowaniem – później niemodyfikowalne).
    func recordUserPrediction(_ tickets: [GeneratedTicket], config: ModelConfig) {
        guard !tickets.isEmpty else { return }
        let target = DrawDay(date: DrawSchedule.nextDraw(), timeZone: DrawSchedule.timeZone)
        let rules = RuleBook.rules(for: target) ?? RuleBook.current
        let model = ModelFactory.make(config)
        let dist = model.distribution(history: draws, rules: rules)
        updateLearning { s in
            let versionId = s.registry.versions.first { $0.config == config }?.id ?? "user-\(config.family.rawValue)"
            if let rec = try? PredictionLedger.append(to: s.ledger, targetDay: target, modelVersionId: versionId, config: config,
                                                      tickets: tickets.map(\.ticket), distribution: dist, origin: "generator") {
                s.ledger.append(rec)
            }
        }
    }

    func refreshPending() async { pendingBackgroundTasks = await BackgroundJobs.pending() }

    // MARK: - Obsługa zadań w tle

    nonisolated static func handleBackground(kind: String, task: BGTask) {
        let work = Task { @MainActor in
            let model = AppModel.shared
            if model.draws.isEmpty { await model.bootstrap() }
            if kind == BackgroundJobs.refreshID {
                await model.sync(trigger: "odświeżanie w tle", runLearningIfNew: false)
                BackgroundJobs.scheduleLearning()
            } else {
                _ = await model.sync(trigger: "uczenie w tle (ładowanie)", runLearningIfNew: false)
                await model.runLearning(deep: false, trigger: "zadanie w tle podczas ładowania")
            }
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = {
            work.cancel()
            Task { @MainActor in AppModel.shared.cancelLearning() }
        }
    }

    // MARK: - Kopia zapasowa

    func makeBackup() throws -> Data {
        let bets = ((try? context.fetch(FetchDescriptor<BetEntity>())) ?? []).map(\.entry)
        let wins = ((try? context.fetch(FetchDescriptor<WinEntity>())) ?? []).map(\.entry)
        let favs = ((try? context.fetch(FetchDescriptor<FavoriteSetEntity>())) ?? []).map {
            BackupPayload.Favorite(createdAt: $0.createdAt, main: $0.mainNumbers, euro: $0.euroNumbers, mode: $0.mode, note: $0.note)
        }
        let payload = BackupPayload(appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0",
                                    exportedAt: Date(), draws: draws, bets: bets, wins: wins, favorites: favs, learning: learning)
        return try DrawCodec.encoder().encode(payload)
    }

    func restoreBackup(_ data: Data) throws -> String {
        let p = try DrawCodec.decoder().decode(BackupPayload.self, from: data)
        let report = importDraws(p.draws)
        let existingBets = Set(((try? context.fetch(FetchDescriptor<BetEntity>())) ?? []).map(\.id))
        for b in p.bets where !existingBets.contains(b.id) { context.insert(BetEntity(b)) }
        let existingWins = Set(((try? context.fetch(FetchDescriptor<WinEntity>())) ?? []).map(\.id))
        for w in p.wins where !existingWins.contains(w.id) { context.insert(WinEntity(w)) }
        for f in p.favorites { context.insert(FavoriteSetEntity(main: f.main, euro: f.euro, mode: f.mode, note: f.note)) }
        try? context.save()
        // Pamięć AI: przyjmujemy kopię tylko, jeśli jej łańcuch prognoz jest nienaruszony i jest dłuższy.
        if PredictionLedger.verify(p.learning.ledger).isEmpty && p.learning.ledger.count >= learning.ledger.count {
            learning = p.learning
            let s = learning
            Task { try? await store.save(s) }
        }
        return L("backup.restored", report.inserted.count, p.bets.count, p.wins.count)
    }

    // MARK: - Dane testów UI

    private func loadUITestFixture() {
        guard draws.isEmpty else { return }
        var rng = Xoshiro256(seed: 1)
        var day = DrawDay("2024-01-02")!
        var fixture: [Draw] = []
        while fixture.count < 150 {
            if RuleBook.current.drawWeekdays.contains(day.weekday) {
                fixture.append(Draw(day: day, main: Sampling.uniformSubset(k: 5, of: 50, using: &rng),
                                    euro: Sampling.uniformSubset(k: 2, of: 12, using: &rng), source: "UI-TEST (syntetyczne)"))
            }
            day = day.adding(days: 1)
        }
        importDraws(fixture)
    }
}

enum AppTab: String, CaseIterable, Identifiable {
    case dashboard, analysis, generator, backtest, models, learning, history, mySets, budget, settings
    var id: String { rawValue }
    var title: String { L("tab.\(rawValue)") }
    var icon: String {
        switch self {
        case .dashboard: return "gauge.with.dots.needle.67percent"
        case .analysis: return "chart.bar.xaxis"
        case .generator: return "wand.and.stars"
        case .backtest: return "checkmark.seal"
        case .models: return "cpu"
        case .learning: return "brain.head.profile"
        case .history: return "clock.arrow.circlepath"
        case .mySets: return "star"
        case .budget: return "creditcard"
        case .settings: return "gearshape"
        }
    }
}
