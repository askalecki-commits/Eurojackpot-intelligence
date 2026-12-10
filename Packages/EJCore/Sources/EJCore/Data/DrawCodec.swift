import Foundation

/// Import/eksport CSV i JSON (rozwiązanie awaryjne i kopia zapasowa).
///
/// Format CSV (nagłówek wymagany, separator `,` lub `;`):
/// `date,draw_number,m1,m2,m3,m4,m5,e1,e2,jackpot,currency,source`
/// Kolumny `draw_number`, `jackpot`, `currency`, `source` są opcjonalne (mogą być puste).
public enum DrawCodec {
    public enum CodecError: Error, CustomStringConvertible {
        case missingHeader
        case missingColumn(String)
        case badRow(line: Int, reason: String)
        public var description: String {
            switch self {
            case .missingHeader: return "Brak nagłówka CSV"
            case .missingColumn(let c): return "Brak kolumny \(c)"
            case .badRow(let l, let r): return "Wiersz \(l): \(r)"
            }
        }
    }

    public struct CSVResult {
        public var draws: [Draw] = []
        public var errors: [CodecError] = []
    }

    public static let csvHeader = "date,draw_number,m1,m2,m3,m4,m5,e1,e2,jackpot,currency,source"

    public static func exportCSV(_ draws: [Draw]) -> String {
        var lines = [csvHeader]
        for d in draws.sorted(by: { $0.day < $1.day }) {
            var cols: [String] = [d.day.iso]
            if let n = d.drawNumber { cols.append(String(n)) } else { cols.append("") }
            for x in d.main { cols.append(String(x)) }
            for x in d.euro { cols.append(String(x)) }
            if let j = d.jackpot { cols.append(String(format: "%.0f", j)) } else { cols.append("") }
            cols.append(d.jackpotCurrency ?? "")
            cols.append(escape(d.source))
            lines.append(cols.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func escape(_ s: String) -> String {
        s.contains(",") || s.contains("\"") ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }

    private static func splitCSVLine(_ line: String, separator: Character) -> [String] {
        var out: [String] = []
        var cur = ""
        var inQuotes = false
        var it = Array(line)
        var i = 0
        while i < it.count {
            let c = it[i]
            if c == "\"" {
                if inQuotes && i + 1 < it.count && it[i + 1] == "\"" { cur.append("\""); i += 1 }
                else { inQuotes.toggle() }
            } else if c == separator && !inQuotes {
                out.append(cur); cur = ""
            } else {
                cur.append(c)
            }
            i += 1
        }
        out.append(cur)
        it.removeAll()
        return out.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    public static func importCSV(_ text: String, defaultSource: String = "import CSV") -> CSVResult {
        var result = CSVResult()
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        guard let headerLine = lines.first else { result.errors.append(.missingHeader); return result }
        let sep: Character = headerLine.contains(";") && !headerLine.contains(",") ? ";" : ","
        let header = splitCSVLine(headerLine.lowercased(), separator: sep)
        func idx(_ name: String) -> Int? { header.firstIndex(of: name) }
        let required = ["date", "m1", "m2", "m3", "m4", "m5", "e1", "e2"]
        for r in required where idx(r) == nil { result.errors.append(.missingColumn(r)) }
        if !result.errors.isEmpty { return result }
        for (n, line) in lines.dropFirst().enumerated() {
            let cols = splitCSVLine(line, separator: sep)
            func val(_ name: String) -> String? {
                guard let i = idx(name), i < cols.count else { return nil }
                let v = cols[i]; return v.isEmpty ? nil : v
            }
            guard let ds = val("date"), let day = DrawDay(ds) else {
                result.errors.append(.badRow(line: n + 2, reason: "niepoprawna data")); continue
            }
            let mains = ["m1", "m2", "m3", "m4", "m5"].compactMap { val($0).flatMap(Int.init) }
            let euros = ["e1", "e2"].compactMap { val($0).flatMap(Int.init) }
            guard mains.count == 5, euros.count == 2 else {
                result.errors.append(.badRow(line: n + 2, reason: "niepełne liczby")); continue
            }
            let jackpot = val("jackpot").flatMap { Double($0.replacingOccurrences(of: " ", with: "")) }
            result.draws.append(Draw(day: day, drawNumber: val("draw_number").flatMap(Int.init), main: mains, euro: euros,
                                     jackpot: jackpot, jackpotCurrency: val("currency"), source: val("source") ?? defaultSource))
        }
        return result
    }

    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        // NaN/∞ mogą wystąpić np. przy pustym zbiorze testowym – nie mogą blokować zapisu pamięci AI.
        e.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return e
    }

    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        d.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return d
    }

    public static func exportJSON(_ draws: [Draw]) throws -> Data {
        try encoder().encode(draws.sorted { $0.day < $1.day })
    }

    public static func importJSON(_ data: Data) throws -> [Draw] {
        try decoder().decode([Draw].self, from: data)
    }
}
