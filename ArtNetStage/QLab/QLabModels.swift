import Foundation

// MARK: - Tempo (MM:SS.cc)

/// Formato e lettura dei timestamp della scheda QLab.
enum QLabTime {
    /// `MM:SS.cc` (minuti, secondi, centesimi). Oltre l'ora i minuti continuano a crescere (es. `75:03.20`).
    static func format(_ t: Double) -> String {
        let cs = Int((max(t, 0) * 100).rounded())
        return String(format: "%02d:%02d.%02d", cs / 6000, (cs / 100) % 60, cs % 100)
    }

    /// Secondi con due decimali, es. `72.35`.
    static func seconds(_ t: Double) -> String { String(format: "%.2f", max(t, 0)) }

    /// Legge `12.5`, `12,5`, `12.5s`, `1:02.30` o `1:02:03.5`. Nil se non è un tempo.
    static func parse(_ raw: String) -> Double? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        for suffix in ["seconds", "second", "secs", "sec", "s"] where s.lowercased().hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        guard !s.isEmpty else { return nil }
        let parts = s.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 3 else { return nil }
        var total = 0.0
        for p in parts {
            guard let v = Double(p), v >= 0 else { return nil }
            total = total * 60 + v
        }
        return total
    }
}

/// Posizione della luce rispetto al soggetto.
enum QLabPosition: String, Codable, CaseIterable, Identifiable {
    case sinistra = "Sinistra"
    case centro = "Centro"
    case destra = "Destra"
    var id: String { rawValue }
}

// MARK: - Dati del progetto QLab

/// Marker manuale sulla traccia.
struct QLabMarker: Codable, Identifiable, Hashable {
    var id = UUID()
    var time: Double
    var label: String
}

/// Parte di QLab salvata nel file `.artnetstage` (campo opzionale: i file ≤ 3.1 non lo contengono).
struct QLabProjectData: Codable, Equatable {
    var audioPath: String?
    var markers: [QLabMarker] = []
    /// Fixture selezionate (UUID delle luci in Catena).
    var selected: [UUID] = []
    /// Suggerimenti, posizione scelta a mano e script per fixture, con l'UUID in forma di stringa come chiave.
    var hints: [String: String] = [:]
    var positions: [String: String] = [:]
    var scripts: [String: String] = [:]
}
