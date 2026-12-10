import SwiftUI
import EJCore

/// Paleta: granat, grafit, złoto (kolory z Assets.xcassets z wariantami jasnym/ciemnym).
enum Theme {
    static let navy = Color("Navy")
    static let graphite = Color("Graphite")
    static let gold = Color("Gold")
    static let card = Color("CardBackground")
    static let positive = Color.green
    static let negative = Color.red
    static let mono = Font.system(.body, design: .monospaced)
    static let monoSmall = Font.system(.caption, design: .monospaced)
}

/// Lokalizacja z możliwością przełączenia języka w aplikacji (niezależnie od języka systemu).
enum L10n {
    static let languageKey = "appLanguage"

    static var languageCode: String {
        let setting = UserDefaults.standard.string(forKey: languageKey) ?? "system"
        if setting != "system" { return setting }
        return (Locale.preferredLanguages.first ?? "pl").hasPrefix("pl") ? "pl" : "en"
    }

    static var bundle: Bundle {
        if let path = Bundle.main.path(forResource: languageCode, ofType: "lproj"), let b = Bundle(path: path) { return b }
        return .main
    }

    static var locale: Locale { Locale(identifier: languageCode == "pl" ? "pl_PL" : "en_GB") }
}

/// Tłumaczenie klucza na bieżący język aplikacji.
func L(_ key: String) -> String { NSLocalizedString(key, bundle: L10n.bundle, comment: "") }

/// Tłumaczenie z formatowaniem (String(format:)).
func L(_ key: String, _ args: CVarArg...) -> String { String(format: L(key), locale: L10n.locale, arguments: args) }

enum Fmt {
    static func pct(_ x: Double, digits: Int = 2) -> String { String(format: "%.\(digits)f%%", x * 100) }
    static func signedPct(_ x: Double, digits: Int = 3) -> String { String(format: "%+.\(digits)f%%", x * 100) }
    static func num(_ x: Double, digits: Int = 3) -> String { String(format: "%.\(digits)f", x) }
    static func p(_ x: Double) -> String { x < 0.0001 ? "<0.0001" : String(format: "%.4f", x) }
    static func money(_ x: Double, currency: String = "PLN") -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = currency
        f.locale = L10n.locale
        return f.string(from: NSNumber(value: x)) ?? String(format: "%.2f %@", x, currency)
    }
    static func date(_ d: Date, time: Bool = false) -> String {
        let f = DateFormatter()
        f.locale = L10n.locale
        f.dateStyle = .medium
        f.timeStyle = time ? .short : .none
        return f.string(from: d)
    }
    static func odds(_ p: Double) -> String { String(format: "1 : %.0f", 1 / p) }
}

struct Card<Content: View>: View {
    let title: String?
    let systemImage: String?
    @ViewBuilder let content: Content

    init(_ title: String? = nil, systemImage: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.systemImage = systemImage; self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                HStack(spacing: 6) {
                    if let systemImage { Image(systemName: systemImage).foregroundStyle(Theme.gold) }
                    Text(title).font(.headline)
                    Spacer()
                }
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.gold.opacity(0.18), lineWidth: 1))
    }
}

struct NumberBall: View {
    let number: Int
    var euro: Bool = false
    var highlighted: Bool = false
    var size: CGFloat = 34

    var body: some View {
        Text("\(number)")
            .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .frame(width: size, height: size)
            .foregroundStyle(euro ? Theme.navy : .white)
            .background(Circle().fill(euro ? Theme.gold : Theme.navy))
            .overlay(Circle().stroke(highlighted ? Color.green : Theme.gold.opacity(euro ? 0 : 0.6), lineWidth: highlighted ? 3 : 1))
            .accessibilityLabel(euro ? "Euro \(number)" : "\(number)")
    }
}

struct TicketView: View {
    let main: [Int]
    let euro: [Int]
    var hitsMain: Set<Int> = []
    var hitsEuro: Set<Int> = []
    var size: CGFloat = 32

    var body: some View {
        HStack(spacing: 5) {
            ForEach(main, id: \.self) { NumberBall(number: $0, highlighted: hitsMain.contains($0), size: size) }
            Rectangle().fill(Theme.gold.opacity(0.5)).frame(width: 1, height: size * 0.8).padding(.horizontal, 2)
            ForEach(euro, id: \.self) { NumberBall(number: $0, euro: true, highlighted: hitsEuro.contains($0), size: size) }
        }
    }
}

struct StatTile: View {
    let label: String
    let value: String
    var footnote: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            if let footnote { Text(footnote).font(.caption2).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Theme.graphite.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Wyraźny baner z wnioskiem naukowym (np. „brak przewagi nad losowym”).
struct VerdictBanner: View {
    let text: String
    let positive: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: positive ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                .foregroundStyle(positive ? Color.orange : Theme.gold)
            Text(text).font(.callout)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((positive ? Color.orange : Theme.gold).opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct DisclaimerText: View {
    var body: some View {
        Text(L("disclaimer.short"))
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}
