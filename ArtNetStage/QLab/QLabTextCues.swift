import Foundation
import AppKit

/// Testo / Teleprompter per marker (v4.9): generazione deterministica (nessuna IA) dello script AppleScript per QLab 5
/// che crea un Group Cue in modalità Timeline con un Text Cue per ogni marker che ha testo e gli Stop Cue che
/// lasciano lo schermo nero nelle parti strumentali (marker con box vuoto).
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

    /// Script completo, sempre identico a parità di marker, testi e opzioni.
    func buildTextCueScript() -> String {
        let sorted = markers.sorted { $0.time < $1.time }
        let stage = Self.plainName(teleprompterStage)
        let size = Int(min(max(teleprompterFontSize, 12), 300).rounded())
        let title = "Teleprompter" + (audioURL.map { " — " + $0.deletingPathExtension().lastPathComponent } ?? "")

        var s = "-- ArtNet Stage \(AppInfo.version) · Text Cue sincronizzati ai marker (QLab 5)\n"
        s += "-- \(sorted.count) marker · \(sorted.filter { hasLyrics($0.id) }.count) con testo · schermata nera nelle sezioni senza testo\n"
        s += "-- Un Group Cue in modalità Timeline: ogni cue parte al tempo del marker (pre wait = secondi dall'inizio del brano).\n"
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

        var activeVar: String?                    // variabile AppleScript con l'id del Text Cue attualmente a schermo
        var activeLabel = ""
        var n = 0

        func stopCue(at t: Double, target: String, name: String) {
            s += "\n    -- \(QLabTime.format(t)) · Stop: \(name)\n"
            s += "    make type \"Stop\"\n"
            s += "    set c to last item of (selected as list)\n"
            s += "    set q name of c to \(Self.asString("Stop testo — " + name))\n"
            s += "    set cue target of c to cue id \(target)\n"
            s += "    set pre wait of c to \(QLabTime.seconds(t))\n"
            s += "    set cID to uniqueID of c\n"
            s += "    move cue id cID to end of cue id grpID\n"
        }

        for m in sorted {
            let name = m.label.isEmpty ? "Marker" : m.label
            if hasLyrics(m.id) {
                // Il testo precedente si spegne al timestamp di questo marker, così i testi non si sovrappongono.
                if let prev = activeVar { stopCue(at: m.time, target: prev, name: activeLabel) }
                n += 1
                let v = "textID\(n)"
                let body = lyrics(for: m.id).trimmingCharacters(in: .newlines)
                s += "\n    -- \(QLabTime.format(m.time)) · \(name)\n"
                s += "    make type \"Text\"\n"
                s += "    set c to last item of (selected as list)\n"
                s += "    set q name of c to \(Self.asString("Testo — " + name))\n"
                s += "    set text of c to \(Self.asString(body))\n"
                s += "    set pre wait of c to \(QLabTime.seconds(m.time))\n"
                s += "    set \(v) to uniqueID of c\n"
                s += "    move cue id \(v) to end of cue id grpID\n"
                if !stage.isEmpty {
                    s += "    my qlTry(\"set surface name of cue id \\\"\" & \(v) & \"\\\" to \\\"\(stage)\\\"\")\n"
                }
                s += "    my qlTry(\"set text format of cue id \\\"\" & \(v) & \"\\\" to {font family:\\\"Helvetica Neue\\\", font size:\(size), alignment:center}\")\n"
                activeVar = v
                activeLabel = name
            } else if let prev = activeVar {
                // Sezione strumentale: si ferma il testo precedente e lo schermo resta nero fino al prossimo marker con testo.
                stopCue(at: m.time, target: prev, name: activeLabel)
                activeVar = nil
            } else {
                s += "\n    -- \(QLabTime.format(m.time)) · \(name): nessun testo (schermo già nero, niente da fermare)\n"
            }
        }

        // Ultimo testo ancora a schermo: si spegne a fine traccia.
        if let prev = activeVar, duration > (sorted.last?.time ?? 0) {
            stopCue(at: duration, target: prev, name: activeLabel)
        }

        s += "end tell\n"
        return s
    }

    func copyTextCueScript() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(buildTextCueScript(), forType: .string)
        let withText = markers.filter { hasLyrics($0.id) }.count
        statusMessage = "Script Text Cue QLab 5 copiato negli appunti (\(markers.count) marker, \(withText) con testo)."
    }
}
