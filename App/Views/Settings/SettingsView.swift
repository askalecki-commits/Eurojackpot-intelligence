import SwiftUI
import UniformTypeIdentifiers
import EJCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(L10n.languageKey) private var language = "system"
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("faceIDEnabled") private var faceIDEnabled = false
    @AppStorage("autoSync") private var autoSync = true
    @State private var apiKey = ""
    @State private var keySaved = false
    @State private var template = ""
    @State private var baseURL = ""
    @State private var exportDoc: ExportDocument?
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var message: String?

    var body: some View {
        Form {
            Section(L("settings.appearance")) {
                Picker(L("settings.language"), selection: $language) {
                    Text(L("settings.system")).tag("system")
                    Text("Polski").tag("pl")
                    Text("English").tag("en")
                }
                .accessibilityIdentifier("settings-language")
                Picker(L("settings.theme"), selection: $appearance) {
                    Text(L("settings.system")).tag("system")
                    Text(L("settings.light")).tag("light")
                    Text(L("settings.dark")).tag("dark")
                }
            }
            Section {
                Toggle(L("settings.faceID", BiometricAuth.biometryName), isOn: $faceIDEnabled)
                    .disabled(!BiometricAuth.isAvailable)
                    .onChange(of: faceIDEnabled) { _, on in
                        if on { Task { if !(await BiometricAuth.authenticate()) { faceIDEnabled = false } } }
                    }
            } header: { Text(L("settings.security")) } footer: { Text(L("settings.privacy")) }
            Section {
                SecureField(L("settings.apiKey"), text: $apiKey).textContentType(.password).autocorrectionDisabled()
                HStack {
                    Button(L("common.save")) {
                        KeychainStore.set(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), for: KeychainStore.lottoAPIKey)
                        apiKey = ""; keySaved = model.hasAPIKey
                    }
                    Spacer()
                    if keySaved { Label(L("settings.keyStored"), systemImage: "key.fill").font(.caption).foregroundStyle(.green) }
                    Button(L("common.delete"), role: .destructive) { KeychainStore.set(nil, for: KeychainStore.lottoAPIKey); keySaved = false }
                }
                .buttonStyle(.borderless)
                Toggle(L("settings.autoSync"), isOn: $autoSync)
                Button(L("sync.now")) { Task { await model.sync(trigger: "ustawienia") } }
                Link(L("settings.getKey"), destination: URL(string: "https://developers.lotto.pl/")!)
                DisclosureGroup(L("settings.advanced")) {
                    TextField("Base URL", text: $baseURL).font(Theme.monoSmall).autocorrectionDisabled().textInputAutocapitalization(.never)
                    TextField("Path template", text: $template, axis: .vertical).font(Theme.monoSmall).autocorrectionDisabled().textInputAutocapitalization(.never)
                    HStack {
                        Button(L("common.save")) {
                            var c = model.apiConfiguration
                            c.baseURL = baseURL; c.historyPathTemplate = template
                            if c.historyURL(index: 1, untilDay: DrawDay(date: Date())) != nil { model.apiConfiguration = c; message = L("settings.saved") }
                            else { message = L("api.error.badURL") }
                        }
                        Spacer()
                        Button(L("settings.reset")) { model.apiConfiguration = LottoAPIConfiguration(); loadConfig() }
                    }.buttonStyle(.borderless)
                    Text(L("settings.templateNote")).font(.caption2)
                }
            } header: { Text(L("settings.dataSource")) } footer: { Text(L("settings.sourceNote")) }
            Section(L("settings.backup")) {
                Button(L("settings.exportBackup"), systemImage: "square.and.arrow.up") {
                    do {
                        exportDoc = ExportDocument(data: try model.makeBackup(), contentType: .json)
                        showExporter = true
                    } catch { message = error.localizedDescription }
                }
                Button(L("settings.importBackup"), systemImage: "square.and.arrow.down") { showImporter = true }
                Text(L("settings.backupNote")).font(.caption2)
            }
            Section(L("settings.integrity")) {
                let errs = PredictionLedger.verify(model.learning.ledger)
                Label(errs.isEmpty ? L("learning.chainOK") : L("learning.chainBroken", errs.count), systemImage: errs.isEmpty ? "checkmark.shield" : "xmark.shield")
                    .foregroundStyle(errs.isEmpty ? Color.green : Color.red)
                Text(L("settings.dbSummary", model.draws.count, model.missingDays.count, model.conflicts.count)).font(.caption)
            }
            if let m = message { Section { Text(m).font(.callout) } }
            Section(L("settings.about")) {
                Text(L("disclaimer.long")).font(.caption)
                Text(L("settings.help")).font(.caption)
                LabeledContent(L("settings.version"), value: (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0") +
                               " (" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1") + ")")
            }
        }
        .navigationTitle(L("tab.settings"))
        .onAppear { keySaved = model.hasAPIKey; loadConfig() }
        .fileExporter(isPresented: $showExporter, document: exportDoc, contentType: .json,
                      defaultFilename: "EuroJackpotIntelligence-backup-\(DrawDay(date: Date()).iso).json") { r in
            if case .success = r { message = L("settings.backupDone") }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do { message = try model.restoreBackup(try Data(contentsOf: url)) } catch { message = error.localizedDescription }
        }
    }

    private func loadConfig() {
        let c = model.apiConfiguration
        baseURL = c.baseURL; template = c.historyPathTemplate
    }
}
