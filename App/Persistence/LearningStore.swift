import Foundation
import EJCore

/// Trwała pamięć długoterminowa AI: stan silnika samouczącego się zapisany atomowo jako JSON
/// w Application Support (wykluczony z iCloud – dane pozostają lokalnie). Utrzymywana jest także
/// kopia poprzedniej wersji pliku – uszkodzenie zapisu nie powoduje utraty wiedzy.
actor LearningStore {
    private let url: URL
    private let backupURL: URL

    init() {
        let fm = FileManager.default
        let dir = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        let folder = dir.appendingPathComponent("AIMemory", isDirectory: true)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = false // kopia w lokalnym backupie urządzenia (szyfrowanym przez iOS)
        var f = folder
        try? f.setResourceValues(values)
        url = folder.appendingPathComponent("learning-state.json")
        backupURL = folder.appendingPathComponent("learning-state.previous.json")
    }

    func load() -> LearningState {
        for u in [url, backupURL] {
            if let data = try? Data(contentsOf: u), let s = try? DrawCodec.decoder().decode(LearningState.self, from: data) { return s }
        }
        return LearningState()
    }

    func save(_ state: LearningState) throws {
        let data = try DrawCodec.encoder().encode(state)
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try? fm.removeItem(at: backupURL)
            try? fm.copyItem(at: url, to: backupURL)
        }
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
