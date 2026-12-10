import Foundation
import Security
import LocalAuthentication
import BackgroundTasks
import SwiftUI
import UniformTypeIdentifiers

/// Bezpieczne przechowywanie klucza API w pęku kluczy (dostępny po pierwszym odblokowaniu – potrzebne w tle).
enum KeychainStore {
    private static let service = "com.eurojackpotintelligence.app"

    static func set(_ value: String?, for account: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static let lottoAPIKey = "lotto-api-key"
}

/// Opcjonalna blokada Face ID / Touch ID / kod urządzenia.
enum BiometricAuth {
    static var isAvailable: Bool {
        var err: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &err)
    }

    static var biometryName: String {
        let c = LAContext()
        _ = c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch c.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        default: return L("settings.passcode")
        }
    }

    static func authenticate() async -> Bool {
        let c = LAContext()
        c.localizedCancelTitle = L("common.cancel")
        do { return try await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: L("lock.reason")) }
        catch { return false }
    }
}

/// Zadania w tle (BackgroundTasks). iOS sam decyduje o faktycznym czasie uruchomienia.
/// - odświeżanie (BGAppRefreshTask): pobranie nowych wyników ok. 2 h po losowaniu,
/// - uczenie (BGProcessingTask): pełny cykl uczenia tylko podczas ładowania telefonu.
enum BackgroundJobs {
    static let refreshID = "com.eurojackpotintelligence.app.refresh"
    static let learningID = "com.eurojackpotintelligence.app.learning"

    static func register(handler: @escaping @Sendable (_ kind: String, _ task: BGTask) -> Void) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshID, using: nil) { handler(refreshID, $0) }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: learningID, using: nil) { handler(learningID, $0) }
    }

    static func scheduleRefresh(nextDraw: Date) {
        let req = BGAppRefreshTaskRequest(identifier: refreshID)
        req.earliestBeginDate = max(Date().addingTimeInterval(15 * 60), nextDraw.addingTimeInterval(2 * 3600))
        try? BGTaskScheduler.shared.submit(req)
    }

    static func scheduleLearning() {
        let req = BGProcessingTaskRequest(identifier: learningID)
        req.requiresExternalPower = true
        req.requiresNetworkConnectivity = false
        req.earliestBeginDate = Date().addingTimeInterval(3600)
        try? BGTaskScheduler.shared.submit(req)
    }

    static func pending() async -> [String] {
        await BGTaskScheduler.shared.pendingTaskRequests().map { "\($0.identifier) ≥ \($0.earliestBeginDate.map { Fmt.date($0, time: true) } ?? "—")" }
    }
}

/// Dokument JSON/CSV do eksportu przez systemowy panel plików.
struct ExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }
    var data: Data
    var contentType: UTType

    init(data: Data, contentType: UTType) { self.data = data; self.contentType = contentType }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
        contentType = configuration.contentType
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
