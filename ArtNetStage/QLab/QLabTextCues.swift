import Foundation
import AppKit

/// Testo / Teleprompter (v4.9, esteso nella 4.12): generazione deterministica (nessuna IA) dello script AppleScript per
/// QLab 5 che crea un Group Cue in modalità Timeline con i Text Cue e gli Stop Cue che lasciano lo schermo nero nelle
/// parti senza testo.
///
/// Sorgente del testo: se nel progetto ci sono REGIONI (4.12) si usano quelle (blocco di testo di ogni regione, marker
/// di testo per le frasi); altrimenti si usano i box per marker luci della 4.9, esattamente come prima.
///
/// Modalità (4.12): «Cambio pagina netto» = un Text Cue per regione, sostituito nettamente dal successivo;
/// «Testo unico scorrevole» = tutto il testo in un'unica sequenza, mostrata a finestre che avanzano a ogni frase.
/// Anticipo (4.12): il pre wait di ogni Text Cue è `max(0, tempo − anticipo)`.
extension QLabSyncModel {

    // MARK: Testi dei marker

    /// Testo del marker (vuoto se non ne ha).
    func lyrics(for id: UUID) -> String { lyrics[id.uuidString] ?? "" }

    /// Imposta il testo del marker. Un box vuoto non lascia traccia nel progetto.
    func setLyrics(_ text: String, for id: UUID) {
        let key = id.uuidString
        if text.isEmpty {
            if lyrics[key] != nil { lyrics[key] = nil }
        } else if lyrics[key] != text {
            lyrics[key] = text
        }
    }

    /// Un box è «vuoto» (sezione strumentale) anche se contiene solo spazi o a capo.
    func hasLyrics(_ id: UUID) -> Bool {
        !lyrics(for: id).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: Script

    /// Testo AppleScript tra virgolette: `\` e `"` protetti, a capo resi con `linefeed`.
    private static func asString(_ s: String) -> String {
        let unified = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = unified.components(separatedBy: "\n").map { line -> String in
            let escaped = line
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }
        return lines.joined(separator: " & linefeed & ")
    }

    /// Per i comandi eseguiti con `run script` (testo dentro testo): nome senza apici né barre.
    private static func plainName(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: " ").replacingOccurrences(of: "\"", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Sorgenti: regioni (4.12) o marker luci (4.9)

    /// Sezione di testo: una regione (con i suoi marker di frase) oppure l'intervallo di un marker luci.
    private struct TeleSection {
        var start: Double
        var end: Double?
        var label: String
        var text: String
        var lineTimes: [Double]
        var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Pagina di testo da creare in QLab: un Text Cue.
    private struct TelePage {
        var time: Double            // istante nominale (inizio regione, frase o marker)
        var appear: Double          // pre wait: max(0, time − anticipo)
        var name: String
        var body: String
        var end: Double?            // fine nominale: lì si ferma il testo, se non arriva prima la pagina successiva
    }

    /// Righe visibili alla volta nella modalità «Testo unico scorrevole».
    static let scrollWindowLines = 8

    /// Vero se lo script usa le regioni (altrimenti i box per marker luci della 4.9).
    var teleprompterUsesRegions: Bool { !regions.isEmpty }

    private var teleprompterSections: [TeleSection] {
        if !regions.isEmpty {
            return regions.sorted { $0.start < $1.start }.map { r in
                TeleSection(start: r.start, end: r.end, label: r.label.isEmpty ? "Regione" : r.label, text: r.text,
                            lineTimes: textMarkers(in: r).map { $0.time })
            }
        }
        let sorted = markers.sorted { $0.time < $1.time }
        let total = duration
        return sorted.enumerated().map { i, m in
            let end: Double? = i + 1 < sorted.count ? sorted[i + 1].time : (total > m.time ? total : nil)
            return TeleSection(start: m.time, end: end, label: m.label.isEmpty ? "Marker" : m.label,
                               text: lyrics(for: m.id), lineTimes: [])
        }
    }

    /// Numeri per l'interfaccia: sezioni con testo, senza testo (schermo nero) e pagine che lo script creerà.
    var teleprompterStats: (withText: Int, blank: Int, pages: Int) {
        let sections = teleprompterSections
        let withText = sections.filter { $0.hasText }.count
        let pages = makeTelePages(sections, mode: teleprompterMode, lead: clampedTeleprompterLead).count
        return (withText, sections.count - withText, pages)
    }

    private var clampedTeleprompterLead: Double { min(max(teleprompterLead, 0), 5) }

    // MARK: Pagine

    private func makeTelePages(_ sections: [TeleSection], mode: QLabTeleprompterMode, lead: Double) -> [TelePage] {
        let withText = sections.filter { $0.hasText }
        var raw: [TelePage] = []

        switch mode {
        case .pagina:
            // Una pagina per sezione con testo: il blocco intero della regione (o del marker).
            for s in withText {
                raw.append(TelePage(time: s.start, appear: max(0, s.start - lead), name: s.label,
                                    body: s.text.trimmingCharacters(in: .newlines), end: s.end))
            }
        case .scorrevole:
            // Sequenza unica: tutte le righe di tutte le sezioni, una dopo l'altra (riga vuota tra le sezioni).
            var all: [String] = []
            var events: [(time: Double, line: Int, name: String)] = []
            for s in withText {
                let lines = Self.textLines(s.text)
                if !all.isEmpty { all.append("") }
                let first = all.count
                all.append(contentsOf: lines)
                events.append((s.start, first, s.label))
                // N-esimo marker di frase della regione = N-esima riga del blocco (i marker in più non hanno una riga).
                for (j, t) in s.lineTimes.enumerated() where j < lines.count {
                    events.append((t, first + j, s.label))
                }
            }
            events.sort { $0.time < $1.time }
            let lastEnd = withText.last?.end
            var previousLine = -1
            for e in events where e.line != previousLine {
                previousLine = e.line
                let upper = min(e.line + Self.scrollWindowLines, all.count)
                let body = all[e.line ..< upper].joined(separator: "\n")
                raw.append(TelePage(time: e.time, appear: max(0, e.time - lead), name: e.name, body: body, end: lastEnd))
            }
        }

        // Due pagine che compaiono nello stesso istante (anticipo che le schiaccia a 0): resta solo l'ultima.
        var pages: [TelePage] = []
        for p in raw {
            if let last = pages.last, abs(last.appear - p.appear) < 0.001 {
                pages[pages.count - 1] = p
            } else {
                pages.append(p)
            }
        }
        return pages
    }

    // MARK: Script

    /// Script completo, sempre identico a parità di marker, regioni, testi e opzioni.
    func buildTextCueScript() -> String {
        let sections = teleprompterSections
        let mode = teleprompterMode
        let lead = clampedTeleprompterLead
        let pages = makeTelePages(sections, mode: mode, lead: lead)
        let stage = Self.plainName(teleprompterStage)
        let size = Int(min(max(teleprompterFontSize, 12), 300).rounded())
        let title = "Teleprompter" + (audioURL.map { " — " + $0.deletingPathExtension().lastPathComponent } ?? "")
        let withText = sections.filter { $0.hasText }.count
        let leadText = String(format: "%.1f", lead)
        let sourceText: String = teleprompterUsesRegions ? "\(sections.count) regioni" : "\(sections.count) marker luci"

        var s = "-- ArtNet Stage \(AppInfo.version) · Text Cue sincronizzati (QLab 5)\n"
        s += "-- Modalità: \(mode.rawValue) · Anticipo: \(leadText) s (pre wait = max(0, tempo − anticipo))\n"
        s += "-- Sorgente: \(sourceText) · \(withText) con testo · \(pages.count) Text Cue\n"
        if mode == .pagina {
            s += "-- Schermata nera nelle sezioni senza testo (il testo precedente si ferma a fine sezione).\n"
        } else {
            s += "-- Testo unico: a ogni frase la sequenza avanza (finestra di \(Self.scrollWindowLines) righe) e sostituisce quella precedente.\n"
        }
        s += "-- Un Group Cue in modalità Timeline: ogni cue parte al suo pre wait (secondi dall'inizio del brano).\n"
        s += "-- Font, dimensione e Video Stage sono impostati con tentativi silenziosi (try): se la tua versione di QLab\n"
        s += "-- non li accetta, regola il primo Text Cue nell'Inspector e duplicalo.\n\n"

        s += "on qlTry(cmd)\n"
        s += "    try\n"
        s += "        run script \"tell application id \\\"com.figure53.QLab.5\\\" to tell front workspace to \" & cmd\n"
        s += "    end try\n"
        s += "end qlTry\n\n"

        s += "tell application id \"com.figure53.QLab.5\" to tell front workspace\n"
        s += "    make type \"Group\"\n"
        s += "    set grp to last item of (selected as list)\n"
        s += "    set q name of grp to \(Self.asString(title))\n"
        s += "    set mode of grp to timeline\n"
        s += "    set grpID to uniqueID of grp\n"

        func stopCue(at t: Double, target: String, name: String) {
            s += "    -- \(QLabTime.format(t)) · Stop: \(name)\n"
            s += "    make type \"Stop\"\n"
            s += "    set c to last item of (selected as list)\n"
            s += "    set q name of c to \(Self.asString("Stop testo — " + name))\n"
            s += "    set cue target of c to cue id \(target)\n"
            s += "    set pre wait of c to \(QLabTime.seconds(t))\n"
            s += "    set cID to uniqueID of c\n"
            s += "    move cue id cID to end of cue id grpID\n"
        }

        for (i, p) in pages.enumerated() {
            let v = "textID\(i + 1)"
            let nominal = abs(p.time - p.appear) > 0.0005 ? " (tempo \(QLabTime.format(p.time)))" : ""
            s += "\n    -- \(QLabTime.format(p.appear))\(nominal) · \(p.name)\n"
            s += "    make type \"Text\"\n"
            s += "    set c to last item of (selected as list)\n"
            s += "    set q name of c to \(Self.asString("Testo — " + p.name))\n"
            s += "    set text of c to \(Self.asString(p.body))\n"
            s += "    set pre wait of c to \(QLabTime.seconds(p.appear))\n"
            s += "    set \(v) to uniqueID of c\n"
            s += "    move cue id \(v) to end of cue id grpID\n"
            if !stage.isEmpty {
                s += "    my qlTry(\"set surface name of cue id \\\"\" & \(v) & \"\\\" to \\\"\(stage)\\\"\")\n"
            }
            s += "    my qlTry(\"set text format of cue id \\\"\" & \(v) & \"\\\" to {font family:\\\"Helvetica Neue\\\", font size:\(size), alignment:center}\")\n"

            // Il testo si spegne alla fine nominale della sezione, oppure — se arriva prima — nel momento esatto in cui
            // compare la pagina successiva (anche con l'anticipo): sostituzione netta, mai due testi sovrapposti.
            var stop = p.end
            if i + 1 < pages.count {
                let next = pages[i + 1].appear
                stop = min(stop ?? next, next)
            }
            if let t = stop, t > p.appear + 0.001 {
                stopCue(at: t, target: v, name: p.name)
            }
        }

        s += "end tell\n"
        return s
    }

    func copyTextCueScript() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(buildTextCueScript(), forType: .string)
        let st = teleprompterStats
        let leadText = String(format: "%.1f", clampedTeleprompterLead)
        statusMessage = "Script Text Cue QLab 5 copiato negli appunti (\(teleprompterMode.rawValue), anticipo \(leadText) s, \(st.pages) Text Cue)."
    }
}
