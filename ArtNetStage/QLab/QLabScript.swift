import Foundation

// MARK: - Eventi letti dallo script

enum QLabValue: Equatable {
    case number(Double)
    case percent(Double)
    case degrees(Double)
    case hertz(Double)
    case rpm(Double)
    case text(String)
}

struct QLabEvent: Equatable {
    var time: Double
    var param: String
    var value: QLabValue
    /// Durata della transizione (secondi). 0 = scatto.
    var fade: Double
    var line: Int
}

struct ParsedScript: Equatable {
    var events: [QLabEvent] = []
    var warnings: [String] = []
    var duration: Double { events.map { $0.time + $0.fade }.max() ?? 0 }
}

/// Interprete tollerante degli script AppleScript per QLab 5. Non esegue AppleScript: ne legge i comandi di luce.
///
/// Riconosce (maiuscole/minuscole indifferenti):
///  - `set light "Beam.pan" to 128`, `set Beam.pan to 50%`, `Beam.dimmer to 255 in 2 seconds` (anche `fade`, `over`, `duration`, `for`)
///  - le stesse righe dentro `set command text of newCue to "…"`
///  - `delay 1.5` / `wait 1.5` (spostano l'istante corrente), `at 01:02.50` (istante assoluto) e
///    `set pre wait of newCue to 12.5` (istante assoluto relativo all'avvio dello script) per il cue Light seguente
///  - valori: numero DMX 0–255, `50%`, `90deg` (pan/tilt), `8hz` (strobo), `30rpm` (prisma), testo (`"Rosso"`, `open`, `static`, `on`, `off`)
enum QLabScriptParser {

    private static let blockComment = try! NSRegularExpression(pattern: #"\(\*[\s\S]*?\*\)"#)
    private static let atRe = try! NSRegularExpression(pattern: #"^at\s+(.+)$"#, options: .caseInsensitive)
    private static let delayRe = try! NSRegularExpression(pattern: #"^(?:delay|wait)\s+\(?\s*([\d.,:]+)\s*\)?\s*(?:s|sec|secs|second|seconds)?$"#, options: .caseInsensitive)
    private static let preWaitRe = try! NSRegularExpression(pattern: #"^set\s+pre\s*wait\s+of\s+.+?\s+to\s+\(?\s*([\d.,:]+)\s*\)?\s*$"#, options: .caseInsensitive)
    private static let cmdTextRe = try! NSRegularExpression(pattern: #"command\s+text\s+of\s+[^"]*?\s+to\s+"(.*)"\s*$"#, options: .caseInsensitive)
    private static let commandRe = try! NSRegularExpression(
        pattern: #"^(?:(?:set|fade)\s+)?(?:light\s+)?(?:"([^"]+)"|([A-Za-z_][\w.\-]*))\s+(?:to|=)\s+(.+?)(?:\s+(?:in|over|fade(?:\s+time)?|duration|for)\s+([\d.,:]+)\s*(?:s|sec|secs|second|seconds)?)?\s*$"#,
        options: .caseInsensitive)
    private static let numberRe = try! NSRegularExpression(pattern: #"^(-?\d+(?:[.,]\d+)?)\s*(%|°|deg|degrees|hz|rpm)?$"#, options: .caseInsensitive)

    private static func groups(_ re: NSRegularExpression, _ s: String) -> [String?]? {
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
    }

    /// Toglie un commento `-- …` che non sia dentro virgolette.
    private static func stripComment(_ line: String) -> String {
        var inQuote = false
        var prev: Character = " "
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\"" && prev != "\\" { inQuote.toggle() }
            if !inQuote && c == "-" && i + 1 < chars.count && chars[i + 1] == "-" {
                return String(chars[0..<i])
            }
            prev = c
            i += 1
        }
        return line
    }

    private static func parseValue(_ raw: String) -> QLabValue {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") { s = String(s.dropFirst().dropLast()) }
        s = s.trimmingCharacters(in: .whitespaces)
        if let g = groups(numberRe, s), let numText = g[1], let n = Double(numText.replacingOccurrences(of: ",", with: ".")) {
            switch (g[2] ?? "").lowercased() {
            case "%": return .percent(n)
            case "°", "deg", "degrees": return .degrees(n)
            case "hz": return .hertz(n)
            case "rpm": return .rpm(n)
            default: return .number(n)
            }
        }
        return .text(s)
    }

    static func parse(_ source: String) -> ParsedScript {
        var result = ParsedScript()
        var src = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        src = src.replacingOccurrences(of: "¬\n", with: " ")
        src = blockComment.stringByReplacingMatches(in: src, options: [], range: NSRange(location: 0, length: (src as NSString).length), withTemplate: "")

        var cursor = 0.0
        var preWait = 0.0
        for (n, rawLine) in src.components(separatedBy: "\n").enumerated() {
            var line = stripComment(rawLine).trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let low = line.lowercased()

            if let g = groups(atRe, line), let text = g[1] {
                if let t = QLabTime.parse(text) { cursor = t }
                else { result.warnings.append("Riga \(n + 1): tempo «\(text)» non riconosciuto.") }
                continue
            }
            if let g = groups(delayRe, line), let text = g[1], let d = QLabTime.parse(text) {
                cursor += d
                continue
            }
            if let g = groups(preWaitRe, line), let text = g[1], let t = QLabTime.parse(text) {
                preWait = t
                continue
            }
            if low.hasPrefix("make ") { preWait = 0; continue }

            var command = line
            if let g = groups(cmdTextRe, line), let inner = g[1] {
                command = inner.replacingOccurrences(of: "\\\"", with: "\"")
            } else if low.hasPrefix("tell ") || low.hasPrefix("end ") || low.hasPrefix("on ") || low.hasPrefix("return") || low.hasPrefix("activate") {
                continue
            }
            line = command.trimmingCharacters(in: .whitespaces)

            guard let g = groups(commandRe, line), let valueText = g[3] else { continue }
            let param = (g[1] ?? g[2] ?? "").trimmingCharacters(in: .whitespaces)
            guard !param.isEmpty else { continue }
            var fade = 0.0
            if g.count > 4, let f = g[4] { fade = QLabTime.parse(f) ?? 0 }
            result.events.append(QLabEvent(time: cursor + preWait, param: param, value: parseValue(valueText), fade: fade, line: n + 1))
        }
        return result
    }
}

// MARK: - Compilazione per una fixture

/// Script risolto sui canali di una fixture: per ogni canale una sequenza di transizioni, valutabile a qualsiasi istante
/// (anche saltando con lo scrubbing).
struct CompiledScript {
    struct Key {
        var t0: Double
        var duration: Double
        var from: Double
        var target: Double
    }
    struct Track {
        var channel: Int
        var keys: [Key]
    }

    var channelCount: Int
    var baseline: [Double]
    var tracks: [Track]
    var warnings: [String]
    var eventCount: Int
    var duration: Double

    static func normalize(_ s: String) -> String {
        s.lowercased().filter { !$0.isWhitespace }
    }

    /// Valore iniziale (prima di qualsiasi evento): pan/tilt al centro, tutto il resto a zero.
    private static func initialValue(_ role: ChannelRole) -> Double {
        (role == .pan || role == .tilt) ? 128 : 0
    }

    static func compile(_ parsed: ParsedScript, profile: FixtureProfile) -> CompiledScript {
        var baseline = profile.channels.map { initialValue($0.role) }
        // Parametro QLab → primo canale con quel nome.
        var byParam: [String: Int] = [:]
        for (i, ch) in profile.channels.enumerated() {
            let key = normalize(ch.qlabParam ?? "")
            if !key.isEmpty, byParam[key] == nil { byParam[key] = i }
        }
        var warnings = parsed.warnings
        var seenMissing = Set<String>()
        var perChannel: [Int: [(QLabEvent, Double, Int)]] = [:]
        var used = 0
        for (order, e) in parsed.events.enumerated() {
            guard let idx = byParam[normalize(e.param)] else {
                if e.param.contains("."), seenMissing.insert(normalize(e.param)).inserted {
                    warnings.append("Parametro «\(e.param)» (riga \(e.line)) non è mappato su nessun canale di questa luce.")
                }
                continue
            }
            guard let target = dmxValue(e.value, channel: profile.channels[idx], profile: profile) else {
                warnings.append("Riga \(e.line): valore non utilizzabile per «\(e.param)».")
                continue
            }
            perChannel[idx, default: []].append((e, target, order))
            used += 1
        }

        var tracks: [Track] = []
        var duration = 0.0
        for (idx, list) in perChannel.sorted(by: { $0.key < $1.key }) {
            let sorted = list.sorted { ($0.0.time, $0.2) < ($1.0.time, $1.2) }
            var keys: [Key] = []
            for (e, target, _) in sorted {
                let from = keys.isEmpty ? baseline[idx] : value(of: keys, at: e.time, baseline: baseline[idx])
                keys.append(Key(t0: e.time, duration: max(e.fade, 0), from: from, target: target))
                duration = max(duration, e.time + max(e.fade, 0))
            }
            tracks.append(Track(channel: idx, keys: keys))
        }
        baseline = baseline.map { min(max($0, 0), 255) }
        return CompiledScript(channelCount: profile.channelCount, baseline: baseline, tracks: tracks,
                              warnings: warnings, eventCount: used, duration: duration)
    }

    private static func value(of keys: [Key], at t: Double, baseline: Double) -> Double {
        guard let k = keys.last(where: { $0.t0 <= t }) else { return baseline }
        if k.duration <= 0 || t >= k.t0 + k.duration { return k.target }
        let u = (t - k.t0) / k.duration
        return k.from + (k.target - k.from) * u
    }

    /// Valori DMX (uno per canale della fixture) all'istante `t` dello script.
    func frame(at t: Double) -> [UInt8] {
        var out = baseline
        for tr in tracks where tr.channel < out.count {
            out[tr.channel] = Self.value(of: tr.keys, at: t, baseline: baseline[tr.channel])
        }
        return out.map { UInt8(min(max($0.rounded(), 0), 255)) }
    }

    // MARK: Conversione valori → DMX

    private static func dmxValue(_ v: QLabValue, channel: ChannelDefinition, profile p: FixtureProfile) -> Double? {
        func clamp(_ x: Double) -> Double { min(max(x, 0), 255) }
        switch (channel.role, v) {
        case (_, .percent(let n)):
            return clamp(n / 100 * 255)

        case (.pan, .degrees(let d)):
            return p.panRange > 0 ? clamp(d / p.panRange * 255) : nil
        case (.tilt, .degrees(let d)):
            return p.tiltRange > 0 ? clamp(d / p.tiltRange * 255) : nil

        case (.strobe, .hertz(let hz)):
            let span = Double(p.strobeActiveTo - p.strobeActiveFrom)
            let f = (hz - FixtureProfile.strobeMinHz) / max(p.strobeMaxHz - FixtureProfile.strobeMinHz, 0.001)
            return clamp(Double(p.strobeActiveFrom) + min(max(f, 0), 1) * span)
        case (.strobe, .text(let s)):
            let t = s.lowercased()
            if ["open", "off", "aperto", "spento", "stop"].contains(t) { return Double(p.strobeOffFrom) }
            return nil

        case (.prism, .text(let s)):
            switch s.lowercased() {
            case "off", "spento", "open", "aperto": return Double(p.prismOffFrom)
            case "static", "fisso", "on": return Double(p.prismStaticFrom)
            case "rotate", "rotazione", "spin": return Double(p.prismRotFrom)
            default: return nil
            }
        case (.prism, .rpm(let rpm)):
            let f = (rpm - p.prismMinRPM) / max(p.prismMaxRPM - p.prismMinRPM, 0.001)
            return clamp(Double(p.prismRotFrom) + min(max(f, 0), 1) * Double(p.prismRotTo - p.prismRotFrom))
        case (.prismRotation, .rpm(let rpm)):
            if rpm <= 0 { return 0 }
            let f = (rpm - p.prismMinRPM) / max(p.prismMaxRPM - p.prismMinRPM, 0.001)
            return clamp(1 + min(max(f, 0), 1) * 254)

        case (.colorWheel, .text(let s)):
            let t = s.lowercased()
            if let slot = channel.wheelSlots.first(where: { $0.name.lowercased() == t })
                ?? channel.wheelSlots.first(where: { $0.name.lowercased().contains(t) }) {
                return Double(slot.from + slot.to) / 2
            }
            return t == "open" || t == "bianco" || t == "white" ? Double(channel.wheelSlots.first?.from ?? 0) : nil

        case (.gobo, .text(let s)):
            let t = s.lowercased()
            if let slot = p.gobos.first(where: { $0.name.lowercased() == t }) ?? p.gobos.first(where: { $0.name.lowercased().contains(t) }) {
                return Double(slot.from + slot.to) / 2
            }
            if t == "open" || t == "aperto" { return Double(p.gobos.first(where: { $0.imageData == nil })?.from ?? 0) }
            return nil

        case (_, .text(let s)):
            switch s.lowercased() {
            case "on", "full", "acceso": return 255
            case "off", "spento": return 0
            case "center", "centro": return 128
            default: return nil
            }

        case (_, .number(let n)), (_, .degrees(let n)), (_, .hertz(let n)), (_, .rpm(let n)):
            return clamp(n)
        }
    }
}
