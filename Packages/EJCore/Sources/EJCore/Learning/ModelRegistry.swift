import Foundation

public enum ModelStatus: String, Codable, CaseIterable, Sendable {
    /// Aktywny model (generuje prognozy i jest oceniany).
    case active
    /// Aktualny mistrz – metoda domyślna generatora.
    case champion
    /// Kandydat: oceniany prospektywnie, nie jest metodą domyślną.
    case challenger
    /// Odrzucony / wycofany (zachowany w historii).
    case retired
}

public struct ValidationSummary: Codable, Hashable, Sendable {
    public var validationBrierSkill: Double
    public var holdoutBrierSkill: Double
    public var holdoutPValue: Double
    public var holdoutDraws: Int
    public var overfitGap: Double
    public var evaluatedAt: Date
}

/// Wersja modelu. Konfiguracja jest niezmienna – każda zmiana parametrów tworzy nową wersję.
public struct ModelVersion: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let family: ModelFamily
    public let version: Int
    public let config: ModelConfig
    public let createdAt: Date
    public let parentId: String?
    public let origin: String
    public var status: ModelStatus
    public var enabled: Bool
    public var validation: ValidationSummary?
    public var statusChangedAt: Date

    public var label: String { "\(family.displayName) v\(version)" }
}

public struct DecisionLogEntry: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case data, evaluation, training, experiment, promotion, rejection, rollback, info, warning
    }
    public let id: UUID
    public let date: Date
    public let kind: Kind
    public let message: String

    public init(kind: Kind, message: String, date: Date = Date()) {
        self.id = UUID(); self.date = date; self.kind = kind; self.message = message
    }
}

/// Rejestr wersji modeli (pamięć długoterminowa – serializowany do trwałego magazynu aplikacji).
public struct ModelRegistry: Codable, Sendable {
    public private(set) var versions: [ModelVersion]

    public init(versions: [ModelVersion] = []) { self.versions = versions }

    /// Rejestr początkowy: wersja 1 każdej rodziny; Uniform jest mistrzem do czasu udowodnienia przewagi.
    public static func bootstrap(now: Date = Date()) -> ModelRegistry {
        var r = ModelRegistry()
        for c in ModelFactory.defaultConfigs() {
            _ = r.register(config: c, parentId: nil, origin: "domyślna konfiguracja", status: c.family == .uniform ? .champion : .active, now: now)
        }
        return r
    }

    @discardableResult
    public mutating func register(config: ModelConfig, parentId: String?, origin: String, status: ModelStatus, now: Date = Date()) -> ModelVersion {
        if let existing = versions.first(where: { $0.config == config }) { return existing } // brak duplikatów konfiguracji
        let next = (versions.filter { $0.family == config.family }.map(\.version).max() ?? 0) + 1
        let v = ModelVersion(id: "\(config.family.rawValue)-v\(next)", family: config.family, version: next, config: config,
                             createdAt: now, parentId: parentId, origin: origin, status: status, enabled: true,
                             validation: nil, statusChangedAt: now)
        versions.append(v)
        return v
    }

    public func version(id: String) -> ModelVersion? { versions.first { $0.id == id } }

    public var champion: ModelVersion {
        versions.first { $0.status == .champion } ?? versions.first { $0.family == .uniform }!
    }

    public var evaluable: [ModelVersion] {
        versions.filter { $0.enabled && $0.status != .retired }
    }

    public var challengers: [ModelVersion] { versions.filter { $0.status == .challenger && $0.enabled } }

    public mutating func setStatus(_ id: String, _ status: ModelStatus, now: Date = Date()) {
        guard let i = versions.firstIndex(where: { $0.id == id }) else { return }
        if status == .champion {
            for j in versions.indices where versions[j].status == .champion {
                versions[j].status = .active
                versions[j].statusChangedAt = now
            }
        }
        versions[i].status = status
        versions[i].statusChangedAt = now
    }

    public mutating func setEnabled(_ id: String, _ enabled: Bool) {
        guard let i = versions.firstIndex(where: { $0.id == id }) else { return }
        // Model referencyjny nie może zostać wyłączony – jest zawsze punktem odniesienia.
        if versions[i].family == .uniform && !enabled { return }
        versions[i].enabled = enabled
    }

    public mutating func setValidation(_ id: String, _ v: ValidationSummary) {
        guard let i = versions.firstIndex(where: { $0.id == id }) else { return }
        versions[i].validation = v
    }

    /// Historia mistrzów (do przywracania poprzedniej wersji).
    public func previousChampionCandidates(excluding id: String) -> [ModelVersion] {
        versions.filter { $0.id != id && $0.validation != nil && $0.status != .retired }
            .sorted { ($0.validation?.holdoutBrierSkill ?? -1) > ($1.validation?.holdoutBrierSkill ?? -1) }
    }
}
