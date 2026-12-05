import Foundation

// MARK: - Modalità e tipi (v4.12)

/// Scheda attiva della finestra QLab e, insieme, modalità dei marker sulla forma d'onda (v4.12, scheda in alto dalla 4.13).
/// Solo interfaccia: non viene salvata nel progetto.
/// `luci` = programmazione luci (genere, luci coinvolte, pacchetto IA) e solo i marker luci sull'onda;
/// `testo` = teleprompter e testi sincronizzati, con sull'onda solo marker di testo e regioni della struttura del brano.
enum QLabWaveformMode: String, CaseIterable, Identifiable {
    case luci = "Luci"
    case testo = "Testo"
    var id: String { rawValue }

    var systemImage: String { self == .luci ? "lightbulb.led.fill" : "text.alignleft" }

    var tooltip: String {
        switch self {
        case .luci: return "Luci: genere musicale, luci coinvolte, Pacchetto per l'IA; sulla forma d'onda solo i marker luci"
        case .testo: return "Testo: Teleprompter e Text Cue; sulla forma d'onda solo marker di testo (inizio frasi) e regioni della struttura (Strofa, Ritornello, Bridge, Assolo…)"
        }
    }
}

/// Comportamento del Teleprompter negli script Text Cue (v4.12).
enum QLabTeleprompterMode: String, Codable, CaseIterable, Identifiable {
    /// Mostra il blocco di testo della regione corrente e lo sostituisce nettamente con quello successivo.
    case pagina = "Cambio pagina netto"
    /// Tutto il testo unito in un'unica sequenza che avanza seguendo regioni e marker delle frasi.
    case scorrevole = "Testo unico scorrevole"
    var id: String { rawValue }
}

/// Marker di testo (v4.12): il punto esatto in cui inizia una frase cantata / vocale.
/// Dentro una regione, i marker di testo corrispondono in ordine alle righe del blocco di testo della regione.
struct QLabTextMarker: Codable, Identifiable, Hashable {
    var id = UUID()
    var time: Double

    init(id: UUID = UUID(), time: Double) {
        self.id = id
        self.time = time
    }

    private enum CodingKeys: String, CodingKey { case id, time }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        time = try c.decode(Double.self, forKey: .time)
    }
}

/// Regione della struttura del brano (v4.12): Strofa 1, Ritornello, Bridge, Assolo… con il proprio blocco di testo.
/// Le regioni non si sovrappongono (il modello le tiene sempre ordinate e distanziate).
struct QLabRegion: Codable, Identifiable, Hashable {
    var id = UUID()
    var start: Double
    var end: Double
    var label: String
    /// Indice nella tavolozza dei colori semitrasparenti (si riparte da capo dopo l'ultimo).
    var colorIndex: Int = 0
    /// Blocco di testo associato (vuoto = parte strumentale: schermo nero nel Teleprompter).
    var text: String = ""

    static let paletteCount = 6

    var length: Double { end - start }

    init(id: UUID = UUID(), start: Double, end: Double, label: String, colorIndex: Int = 0, text: String = "") {
        self.id = id
        self.start = start
        self.end = end
        self.label = label
        self.colorIndex = colorIndex
        self.text = text
    }

    private enum CodingKeys: String, CodingKey { case id, start, end, label, colorIndex, text }

    /// Tollerante: ogni campo tranne l'intervallo è opzionale.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        start = try c.decode(Double.self, forKey: .start)
        end = try c.decode(Double.self, forKey: .end)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        colorIndex = try c.decodeIfPresent(Int.self, forKey: .colorIndex) ?? 0
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
    }
}

// MARK: - Operazioni sul modello

extension QLabSyncModel {

    /// Lunghezza minima di una regione, in secondi.
    static let minRegionLength = 0.2

    /// Etichette suggerite dal menu delle regioni (si possono sempre scrivere a mano).
    static let regionLabelPresets = ["Intro", "Strofa 1", "Strofa 2", "Pre-ritornello", "Ritornello", "Bridge", "Assolo", "Finale"]

    /// Cosa si sta trascinando di una regione.
    enum RegionEdit { case move, start, end }

    private var timeCeiling: Double { duration > 0 ? duration : Double.greatestFiniteMagnitude }

    private func clampTime(_ t: Double) -> Double { min(max(t, 0), timeCeiling) }

    // MARK: Selezione (esclusiva tra regione e marker di testo)

    func selectRegion(_ id: UUID?) {
        if selectedRegionID != id { selectedRegionID = id }
        if id != nil, selectedTextMarkerID != nil { selectedTextMarkerID = nil }
    }

    func selectTextMarker(_ id: UUID?) {
        if selectedTextMarkerID != id { selectedTextMarkerID = id }
        if id != nil, selectedRegionID != nil { selectedRegionID = nil }
    }

    // MARK: Marker di testo

    @discardableResult
    func addTextMarker(at time: Double) -> UUID {
        let m = QLabTextMarker(time: clampTime(time))
        textMarkers.append(m)
        textMarkers.sort { $0.time < $1.time }
        selectTextMarker(m.id)
        return m.id
    }

    func removeTextMarker(_ id: UUID) {
        textMarkers.removeAll { $0.id == id }
        if selectedTextMarkerID == id { selectedTextMarkerID = nil }
    }

    func setTextMarkerTime(_ id: UUID, _ time: Double) {
        guard let i = textMarkers.firstIndex(where: { $0.id == id }) else { return }
        let t = clampTime(time)
        guard textMarkers[i].time != t else { return }
        textMarkers[i].time = t
        textMarkers.sort { $0.time < $1.time }
    }

    // MARK: Regioni

    func region(_ id: UUID) -> QLabRegion? { regions.first { $0.id == id } }

    /// Regione che contiene l'istante `t` (inizio incluso, fine esclusa).
    func region(at t: Double) -> QLabRegion? {
        regions.first { t >= $0.start - 0.0005 && t < $0.end }
    }

    /// Spazio libero attorno a `t`: nil se `t` cade dentro un'altra regione.
    func freeBounds(around t: Double, excluding id: UUID? = nil) -> (lo: Double, hi: Double)? {
        var lo = 0.0
        var hi = timeCeiling
        for r in regions where r.id != id {
            if t > r.start && t < r.end { return nil }
            if r.end <= t { lo = max(lo, r.end) }
            if r.start >= t { hi = min(hi, r.start) }
        }
        return (lo, hi)
    }

    /// Anteprima del trascinamento che crea una regione: parte dal punto del click e si ferma contro le regioni vicine.
    func regionDraft(anchor: Double, current: Double) -> (start: Double, end: Double)? {
        guard let b = freeBounds(around: clampTime(anchor)) else { return nil }
        let a = min(max(clampTime(anchor), b.lo), b.hi)
        let c = min(max(clampTime(current), b.lo), b.hi)
        let s = min(a, c), e = max(a, c)
        if e - s > 0.01 { return (start: s, end: e) }
        return nil
    }

    /// Crea una regione (se c'è spazio libero a sufficienza), la seleziona e ne restituisce l'id.
    @discardableResult
    func addRegion(start: Double, end: Double, label: String? = nil) -> UUID? {
        guard let d = regionDraft(anchor: start, current: end), d.end - d.start >= Self.minRegionLength else {
            statusMessage = "Qui non c'è spazio libero per una regione (minimo \(String(format: "%.1f", Self.minRegionLength)) s, senza sovrapporsi alle altre)."
            return nil
        }
        let color = ((regions.map { $0.colorIndex }.max() ?? -1) + 1) % QLabRegion.paletteCount
        let r = QLabRegion(start: d.start, end: d.end, label: label ?? "Regione \(regions.count + 1)", colorIndex: color)
        regions.append(r)
        regions.sort { $0.start < $1.start }
        selectRegion(r.id)
        return r.id
    }

    func removeRegion(_ id: UUID) {
        regions.removeAll { $0.id == id }
        if selectedRegionID == id { selectedRegionID = nil }
    }

    /// Spazio disponibile per `r` tra la regione che la precede e quella che la segue.
    private func neighbours(of r: QLabRegion) -> (lo: Double, hi: Double) {
        var lo = 0.0
        var hi = timeCeiling
        for o in regions where o.id != r.id {
            if o.start < r.start { lo = max(lo, o.end) } else { hi = min(hi, o.start) }
        }
        return (min(lo, r.start), max(hi, r.end))
    }

    /// Intervallo risultante da un trascinamento di `delta` secondi, già limitato alle regioni vicine, ai bordi della
    /// traccia e alla lunghezza minima. Non modifica nulla: serve per l'anteprima durante il gesto.
    func previewRegion(_ id: UUID, edit: RegionEdit, origStart: Double, origEnd: Double, delta: Double) -> (start: Double, end: Double)? {
        guard let r = region(id) else { return nil }
        let nb = neighbours(of: r)
        switch edit {
        case .move:
            let len = origEnd - origStart
            let s = min(max(origStart + delta, nb.lo), max(nb.hi - len, nb.lo))
            return (start: s, end: s + len)
        case .start:
            let s = min(max(origStart + delta, nb.lo), origEnd - Self.minRegionLength)
            return (start: s, end: origEnd)
        case .end:
            let e = max(min(origEnd + delta, nb.hi), origStart + Self.minRegionLength)
            return (start: origStart, end: e)
        }
    }

    func setRegionRange(_ id: UUID, start: Double, end: Double) {
        guard let i = regions.firstIndex(where: { $0.id == id }) else { return }
        guard regions[i].start != start || regions[i].end != end else { return }
        regions[i].start = start
        regions[i].end = end
        regions.sort { $0.start < $1.start }
    }

    func setRegionStart(_ id: UUID, _ t: Double) {
        guard let r = region(id),
              let p = previewRegion(id, edit: .start, origStart: r.start, origEnd: r.end, delta: clampTime(t) - r.start) else { return }
        setRegionRange(id, start: p.start, end: p.end)
    }

    func setRegionEnd(_ id: UUID, _ t: Double) {
        guard let r = region(id),
              let p = previewRegion(id, edit: .end, origStart: r.start, origEnd: r.end, delta: clampTime(t) - r.end) else { return }
        setRegionRange(id, start: p.start, end: p.end)
    }

    func setRegionLabel(_ id: UUID, _ label: String) {
        guard let i = regions.firstIndex(where: { $0.id == id }), regions[i].label != label else { return }
        regions[i].label = label
    }

    func setRegionColor(_ id: UUID, _ index: Int) {
        guard let i = regions.firstIndex(where: { $0.id == id }), regions[i].colorIndex != index else { return }
        regions[i].colorIndex = index
    }

    func regionText(_ id: UUID) -> String { region(id)?.text ?? "" }

    func setRegionText(_ text: String, for id: UUID) {
        guard let i = regions.firstIndex(where: { $0.id == id }), regions[i].text != text else { return }
        regions[i].text = text
    }

    // MARK: Collegamento marker di testo ⇄ righe del blocco

    /// Righe non vuote di un blocco di testo.
    static func textLines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Marker di testo che cadono dentro la regione, in ordine di tempo.
    func textMarkers(in region: QLabRegion) -> [QLabTextMarker] {
        textMarkers
            .filter { $0.time >= region.start - 0.0005 && $0.time < region.end }
            .sorted { $0.time < $1.time }
    }

    /// Riga del blocco di testo a cui corrisponde il marker (l'N-esimo marker della regione = la N-esima riga).
    func phrase(for marker: QLabTextMarker) -> String? {
        guard let r = region(at: marker.time) else { return nil }
        guard let index = textMarkers(in: r).firstIndex(where: { $0.id == marker.id }) else { return nil }
        let lines = Self.textLines(r.text)
        return index < lines.count ? lines[index] : nil
    }
}
