import Foundation
import AppKit
import AVFoundation
import Combine
import UniformTypeIdentifiers

/// Tempo di riproduzione, separato dal modello principale: cambia 60 volte al secondo e deve aggiornare solo
/// la testina e l'orologio, non l'intera scheda (né le altre schede).
final class QLabClock: ObservableObject {
    @Published var time: Double = 0
}

enum QLabTransport: Equatable {
    case stopped, playing, paused
}

/// Stato e logica della scheda QLab: analisi audio, marker, luci coinvolte (posizione e suggerimenti), riproduzione
/// della base e generazione del pacchetto di testo per l'AI. Dalla 4.1 non c'è più un simulatore di script: l'anteprima
/// 3D arriva dai pacchetti Art-Net reali inviati da QLab 5.
final class QLabSyncModel: ObservableObject {

    // Traccia
    @Published private(set) var audioURL: URL?
    @Published private(set) var analysis: AudioAnalysis?
    @Published private(set) var isAnalyzing = false
    @Published var statusMessage: String?
    @Published var markers: [QLabMarker] = []
    /// Marker selezionato (evidenziato sulla waveform e nell'elenco). Stato di sola interfaccia, non salvato.
    @Published var selectedMarkerID: UUID?
    /// Genere musicale del brano (incluso nel pacchetto per l'AI).
    @Published var genre: QLabGenre?
    @Published var customGenre: String = ""
    private var autoImported = false

    // Luci coinvolte
    @Published var selected: [UUID] = []
    /// Suggerimenti scritti accanto a ogni luce.
    @Published var hints: [String: String] = [:]
    /// Posizione scelta a mano (se assente vale quella rilevata dalla coordinata X).
    @Published var positions: [String: String] = [:]

    // Trasporto
    @Published private(set) var transport: QLabTransport = .stopped
    let clock = QLabClock()

    private weak var patch: PatchManager?
    private weak var scene: SceneModel?
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var bag = Set<AnyCancellable>()

    init(patch: PatchManager, scene: SceneModel) {
        self.patch = patch
        self.scene = scene
        patch.$patched
            .receive(on: DispatchQueue.main)
            .sink { [weak self] fixtures in
                guard let self else { return }
                let ids = Set(fixtures.map { $0.id })
                let pruned = self.selected.filter { ids.contains($0) }
                if pruned != self.selected { self.selected = pruned }
            }
            .store(in: &bag)
    }

    deinit { timer?.invalidate() }

    // MARK: - Dati del progetto

    var projectData: QLabProjectData {
        QLabProjectData(audioPath: audioURL?.path, markers: markers, selected: selected, hints: hints, positions: positions,
                         genre: genre, customGenre: customGenre, autoImported: autoImported)
    }

    /// Ripristina i dati dal file di scena. Passando nil (file senza QLab) la scheda torna vuota.
    func load(_ data: QLabProjectData?) {
        stopPlayback()
        markers = data?.markers ?? []
        selected = data?.selected ?? []
        hints = data?.hints ?? [:]
        positions = data?.positions ?? [:]
        genre = data?.genre
        customGenre = data?.customGenre ?? ""
        autoImported = data?.autoImported ?? false
        selectedMarkerID = nil
        analysis = nil
        audioURL = nil
        player = nil
        statusMessage = nil
        if let path = data?.audioPath {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: path) {
                loadAudio(url: url)
            } else {
                statusMessage = "Traccia audio non trovata: \(url.lastPathComponent). Importala di nuovo."
            }
        }
    }

    // MARK: - Audio

    func importAudio() {
        let panel = NSOpenPanel()
        panel.title = "Importa traccia audio"
        panel.prompt = "Importa"
        panel.allowedContentTypes = [.wav, .mp3, .aiff, .mpeg4Audio, .audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadAudio(url: url)
    }

    func loadAudio(url: URL) {
        stopPlayback()
        audioURL = url
        analysis = nil
        statusMessage = nil
        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.prepareToPlay()
            player = p
        } catch {
            player = nil
            statusMessage = "Impossibile aprire l'audio: \(error.localizedDescription)"
            return
        }
        isAnalyzing = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try AudioAnalyzer.analyze(url: url) }
            DispatchQueue.main.async {
                guard let self, self.audioURL == url else { return }
                self.isAnalyzing = false
                switch result {
                case .success(let a):
                    self.analysis = a
                    self.importAutomaticMarkers(from: a)
                case .failure(let e): self.statusMessage = "Analisi non riuscita: \(e.localizedDescription)"
                }
            }
        }
    }

    /// «Rimuovi audio»: ferma la riproduzione, azzera traccia, analisi e waveform e toglie i marker automatici della
    /// traccia (quelli personalizzati restano). Un'analisi ancora in corso viene ignorata al suo termine.
    func clearAudio() {
        stopPlayback()
        player = nil
        audioURL = nil
        analysis = nil
        isAnalyzing = false
        statusMessage = nil
        markers.removeAll { $0.kind.isAutomatic }
        if let id = selectedMarkerID, !markers.contains(where: { $0.id == id }) { selectedMarkerID = nil }
        autoImported = false
    }

    /// Durata della traccia (0 se non c'è audio).
    var duration: Double { player?.duration ?? analysis?.duration ?? 0 }

    var canPlay: Bool { player != nil }

    // MARK: - Marker

    /// Dalla 4.2 i cambi di sezione e i picchi rilevati diventano marker veri, modificabili come quelli manuali.
    /// Si importano una sola volta per progetto: se l'utente li cancella, non tornano.
    private func importAutomaticMarkers(from a: AudioAnalysis) {
        guard !autoImported else { return }
        autoImported = true
        var new: [QLabMarker] = a.sections.map {
            QLabMarker(time: $0.start, label: $0.label, kind: .section)
        }
        new += a.peaks.enumerated().map { QLabMarker(time: $0.element.time, label: "Picco \($0.offset + 1)", kind: .peak) }
        markers.append(contentsOf: new)
        markers.sort { $0.time < $1.time }
    }

    /// Rilegge l'analisi e rimette i marker automatici mancanti (dopo che sono stati cancellati).
    func restoreAutomaticMarkers() {
        guard let a = analysis else { return }
        markers.removeAll { $0.kind.isAutomatic }
        autoImported = false
        importAutomaticMarkers(from: a)
    }

    @discardableResult
    func addMarker(at time: Double, label: String? = nil) -> UUID {
        let n = markers.filter { $0.kind == .manual }.count + 1
        let m = QLabMarker(time: max(time, 0), label: label ?? "Marker \(n)", kind: .manual)
        markers.append(m)
        markers.sort { $0.time < $1.time }
        selectedMarkerID = m.id
        return m.id
    }

    func removeMarker(_ id: UUID) {
        markers.removeAll { $0.id == id }
        if selectedMarkerID == id { selectedMarkerID = nil }
    }

    /// Elimina il marker selezionato. Restituisce true se ne è stato eliminato uno.
    @discardableResult
    func deleteSelectedMarker() -> Bool {
        guard let id = selectedMarkerID, markers.contains(where: { $0.id == id }) else { return false }
        removeMarker(id)
        return true
    }

    func setMarkerTime(_ id: UUID, _ time: Double) {
        guard let i = markers.firstIndex(where: { $0.id == id }) else { return }
        let t = min(max(time, 0), duration > 0 ? duration : .greatestFiniteMagnitude)
        guard markers[i].time != t else { return }
        markers[i].time = t
        markers.sort { $0.time < $1.time }
    }

    func setMarkerLabel(_ id: UUID, _ label: String) {
        guard let i = markers.firstIndex(where: { $0.id == id }), markers[i].label != label else { return }
        markers[i].label = label
    }

    // MARK: - Luci coinvolte

    func isSelected(_ id: UUID) -> Bool { selected.contains(id) }

    func setSelected(_ id: UUID, _ on: Bool) {
        if on, !selected.contains(id) {
            let order = (patch?.patched ?? []).map { $0.id }       // ordine = ordine della Catena
            selected.append(id)
            selected.sort { (order.firstIndex(of: $0) ?? 0) < (order.firstIndex(of: $1) ?? 0) }
        } else if !on {
            selected.removeAll { $0 == id }
        }
    }

    var selectedFixtures: [PatchedFixture] {
        (patch?.patched ?? []).filter { selected.contains($0.id) }
    }

    /// Soggetto = primo manichino/Kevin in scena (altrimenti l'asse centrale del palco, X = 0).
    private var subjectX: Double {
        scene?.objects.first(where: { $0.kind.isFigure })?.x ?? 0
    }

    /// Rilevata dalla coordinata X della luce rispetto al soggetto: X minore → Sinistra, maggiore → Destra.
    func autoPosition(of f: PatchedFixture) -> QLabPosition {
        let dx = f.x - subjectX
        if abs(dx) < 0.05 { return .centro }
        return dx < 0 ? .sinistra : .destra
    }

    func position(of f: PatchedFixture) -> QLabPosition {
        positions[f.id.uuidString].flatMap(QLabPosition.init(rawValue:)) ?? autoPosition(of: f)
    }

    func setPosition(_ p: QLabPosition, of f: PatchedFixture) {
        if p == autoPosition(of: f) { positions[f.id.uuidString] = nil } else { positions[f.id.uuidString] = p.rawValue }
    }

    // MARK: - Trasporto (solo audio)

    func play() {
        guard let p = player, transport != .playing else { return }
        if p.currentTime >= p.duration - 0.05 { p.currentTime = 0; clock.time = 0 }
        p.play()
        transport = .playing
        startTimer()
    }

    func pause() {
        guard transport == .playing else { return }
        player?.pause()
        timer?.invalidate()
        timer = nil
        transport = .paused
    }

    func togglePlay() { transport == .playing ? pause() : play() }

    func stop() { stopPlayback() }

    private func stopPlayback() {
        player?.stop()
        player?.currentTime = 0
        timer?.invalidate()
        timer = nil
        if transport != .stopped { transport = .stopped }
        clock.time = 0
    }

    func seek(to time: Double) {
        let t = min(max(time, 0), duration)
        player?.currentTime = t
        clock.time = t
    }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Aggiorna solo l'orologio (osservato dalla testina e dall'etichetta del tempo), mai il modello intero.
    private func tick() {
        guard let p = player else { return }
        clock.time = p.currentTime
        if !p.isPlaying { stopPlayback() }                       // fine traccia
    }

    // MARK: - Pacchetto per l'AI

    /// Funzioni escluse dalla tabella: canali fini 16-bit, comandi di reset/controllo e canali inutilizzati.
    private static let hiddenRoles: Set<ChannelRole> = [.panFine, .tiltFine, .reset, .macro, .custom]

    private func clean(_ s: String?) -> String? {
        guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return s.trimmingCharacters(in: .whitespaces)
    }

    private func param(_ p: FixtureProfile, _ role: ChannelRole) -> String? {
        p.channels.first(where: { $0.role == role }).flatMap { clean($0.qlabParam) }
    }

    /// Gruppi Pan/Tilt/Speed, ruota colori, RGB(W), pixel, strobo, gobo, prisma: solo quelli presenti nella fixture,
    /// sempre con numeri interi 0–255.
    private func legend(for f: PatchedFixture) -> String {
        let p = f.profile
        var out = ""
        func has(_ r: ChannelRole) -> Bool { p.hasChannel(r) }
        func name(_ r: ChannelRole) -> String { param(p, r).map { "`\($0)`" } ?? "(parametro non mappato)" }

        out += "- Dimmer \(has(.dimmer) ? name(.dimmer) + ": " : "")numero intero 0–255 (0 = spento, 255 = massima intensità).\n"
        if has(.pan) || has(.tilt) {
            var names: [String] = []
            if has(.pan) { names.append("Pan \(name(.pan))") }
            if has(.tilt) { names.append("Tilt \(name(.tilt))") }
            out += "- \(names.joined(separator: ", ")): numeri interi 0–255, con 128 = centro.\n"
            if has(.panTiltSpeed) {
                out += "- Pan/Tilt Speed \(name(.panTiltSpeed)): imposta `0` nel setup iniziale per ottenere la risposta immediata dei motori.\n"
            }
        }
        if has(.colorWheel), let wheel = p.channels.first(where: { $0.role == .colorWheel }) {
            out += "- Color Wheel \(name(.colorWheel)): usa solo questi valori interi 0–255 (un valore qualsiasi dentro l'intervallo seleziona quel colore):\n"
            if wheel.wheelSlots.isEmpty { out += "  - (nessun colore configurato: usa 0)\n" }
            for slot in wheel.wheelSlots.sorted(by: { $0.from < $1.from }) {
                out += "  - \(slot.from)–\(slot.to) = \(slot.name)\n"
            }
        }
        let hasRGB = has(.red) || has(.green) || has(.blue)
        if hasRGB {
            let white = has(.white)
            var names: [String] = []
            if has(.red) { names.append("Rosso \(name(.red))") }
            if has(.green) { names.append("Verde \(name(.green))") }
            if has(.blue) { names.append("Blu \(name(.blue))") }
            if white { names.append("Bianco \(name(.white))") }
            out += "- Colore a miscelazione additiva \(white ? "RGBW" : "RGB"): \(names.joined(separator: ", ")), ciascuno un numero intero 0–255. "
            out += white
                ? "Esempi: Rosso 255,0,0,0 · Verde 0,255,0,0 · Blu 0,0,255,0 · Bianco 0,0,0,255 (oppure 255,255,255,0).\n"
                : "Esempi: Rosso 255,0,0 · Verde 0,255,0 · Blu 0,0,255 · Bianco 255,255,255.\n"
        }
        let layout = p.pixelLayout
        if layout.count > 1 {
            let hasW = layout.contains { $0.w != nil }
            out += "- Barra multi-pixel: **\(layout.count) pixel indipendenti** (Pixel 1 … Pixel \(layout.count)), ciascuno \(hasW ? "RGBW" : "RGB") con i propri parametri QLab (vedi tabella). "
            out += "Puoi programmare sia accensioni uniformi su tutta la barra sia effetti pixel: onde, simmetrie centro-lati, inseguimenti (chase) a tempo di beat.\n"
        }
        if has(.strobe) {
            out += "- Strobe \(name(.strobe)): `\(p.strobeOffFrom)`–`\(p.strobeOffTo)` = shutter aperto, nessuno strobo (usa `0` per spegnerlo); `\(p.strobeActiveFrom)`–`\(p.strobeActiveTo)` = strobo attivo, più il valore è alto più è veloce.\n"
        }
        if has(.gobo) {
            out += "- Gobo \(name(.gobo)): valori interi 0–255, `0` = gobo aperto."
            if p.gobos.isEmpty { out += "\n" } else {
                out += " Intervalli:\n"
                for g in p.gobos.sorted(by: { $0.from < $1.from }) { out += "  - \(g.from)–\(g.to) = \(g.name)\n" }
            }
        }
        if has(.prism) {
            out += "- Prism \(name(.prism)), 3 intervalli: `\(p.prismOffFrom)`–`\(p.prismOffTo)` = prisma spento (usa `0`); `\(p.prismStaticFrom)`–`\(p.prismStaticTo)` = prisma inserito fisso; `\(p.prismRotFrom)`–`\(p.prismRotTo)` = prisma inserito in rotazione (più alto = più veloce).\n"
        }
        if has(.prismRotation) {
            out += "- Prism Rotation \(name(.prismRotation)): `0` = ferma, `1`–`255` = rotazione sempre più veloce (agisce a prisma inserito).\n"
        }
        return out
    }

    private func fixtureSection(_ f: PatchedFixture, number: Int, total: Int) -> String {
        let p = f.profile
        let pos = position(of: f).rawValue
        var s = "### Luce \(number) di \(total): \(f.label) — \(p.modelName) (\(p.type.rawValue))\n"
        s += "- Posizione rispetto al soggetto: **\(pos)**\n"
        s += "- Universo \(f.universe), indirizzo DMX \(f.startAddress)–\(f.endAddress) (\(p.channelCount) canali)\n"
        s += "- Intestazione obbligatoria dello script: `=== SCRIPT \(number) di \(total) · \(f.label) (\(pos)) ===`\n\n"

        s += "| Canale | DMX | Funzione | Parametro QLab |\n|---|---|---|---|\n"
        for (i, ch) in p.channels.enumerated() where !Self.hiddenRoles.contains(ch.role) {
            let qp = clean(ch.qlabParam).map { "`\($0)`" } ?? "— (non mappato: non usarlo)"
            let extra = (ch.role.isPixelRole || ch.name.isEmpty) ? "" : " (\(ch.name))"
            s += "| CH \(i + 1) | \(f.startAddress + i) | \(ch.role.label)\(extra) | \(qp) |\n"
        }
        s += "\nLegenda dei valori (solo numeri interi grezzi 0–255, niente decimali, niente nomi tra virgolette, niente unità come %, deg, hz, rpm):\n"
        s += legend(for: f)

        let userHint = (hints[f.id.uuidString] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        s += "\nSuggerimenti per questa luce:\n> "
        s += userHint.isEmpty
            ? "(nessuna indicazione: proponi un disegno luci coerente con la musica e con la posizione \(pos))\n"
            : userHint.replacingOccurrences(of: "\n", with: "\n> ") + "\n"
        return s
    }

    /// Esempio AppleScript con i parametri reali della prima luce.
    private func example(for f: PatchedFixture?, total: Int) -> String {
        let p = f?.profile
        func pn(_ r: ChannelRole, _ fallback: String) -> String { p.flatMap { param($0, r) } ?? fallback }
        let name = f?.label ?? "Luce"
        let pos = f.map { position(of: $0).rawValue } ?? "Centro"
        let dimmer = pn(.dimmer, "Beam.dimmer")
        var setup = ["\(dimmer) = 0"]
        var move: [String] = []
        if p?.hasChannel(.pan) ?? true { setup.append("\(pn(.pan, "Beam.pan")) = 128"); move.append("\(pn(.pan, "Beam.pan")) = 200") }
        if p?.hasChannel(.tilt) ?? true { setup.append("\(pn(.tilt, "Beam.tilt")) = 128"); move.append("\(pn(.tilt, "Beam.tilt")) = 90") }
        if p?.hasChannel(.panTiltSpeed) ?? false { setup.append("\(pn(.panTiltSpeed, "Beam.speed")) = 0") }
        if p?.hasChannel(.colorWheel) ?? false { setup.append("\(pn(.colorWheel, "Beam.color")) = 0") }
        if p?.hasChannel(.red) ?? false { setup.append("\(pn(.red, "Par.red")) = 0"); setup.append("\(pn(.green, "Par.green")) = 0"); setup.append("\(pn(.blue, "Par.blue")) = 0") }
        func joined(_ lines: [String]) -> String { lines.map { "\"\($0)\"" }.joined(separator: " & return & ") }

        var s = "```applescript\n"
        s += "-- === SCRIPT 1 di \(total) · \(name) (\(pos)) ===\n"
        s += "tell application id \"com.figure53.QLab.5\" to tell front workspace\n"
        s += "    -- Setup iniziale (tempo 0.0)\n"
        s += "    make type \"Light\"\n"
        s += "    set newCue to last item of (selected as list)\n"
        s += "    set q name of newCue to \"Setup iniziale\"\n"
        s += "    set pre wait of newCue to 0.0\n"
        s += "    set duration of newCue to 0.0\n"
        s += "    set command text of newCue to \(joined(setup))\n\n"
        s += "    -- Ingresso: dissolvenza morbida del dimmer a 12.0 s\n"
        s += "    make type \"Light\"\n"
        s += "    set newCue to last item of (selected as list)\n"
        s += "    set q name of newCue to \"Intro - dimmer\"\n"
        s += "    set pre wait of newCue to 12.0\n"
        s += "    set duration of newCue to 2.0\n"
        s += "    set command text of newCue to \"\(dimmer) = 120\"\n"
        if !move.isEmpty {
            s += "\n    -- Movimento continuo: la durata arriva esattamente alla cue di movimento successiva (16.0 - 12.0 = 4.0)\n"
            s += "    make type \"Light\"\n"
            s += "    set newCue to last item of (selected as list)\n"
            s += "    set q name of newCue to \"Movimento 1\"\n"
            s += "    set pre wait of newCue to 12.0\n"
            s += "    set duration of newCue to 4.0\n"
            s += "    set command text of newCue to \(joined(move))\n"
        }
        s += "\n    -- Fine brano: blackout\n"
        s += "    make type \"Light\"\n"
        s += "    set newCue to last item of (selected as list)\n"
        s += "    set q name of newCue to \"Blackout\"\n"
        s += "    set pre wait of newCue to 180.0\n"
        s += "    set duration of newCue to 0.0\n"
        s += "    set command text of newCue to \"\(dimmer) = 0\"\n"
        s += "end tell\n```\n"
        return s
    }

    private var genreName: String {
        let c = customGenre.trimmingCharacters(in: .whitespacesAndNewlines)
        return c.isEmpty ? "genere non specificato" : c
    }

    private var genreDescription: String {
        guard let g = genre else { return "non indicato" }
        return g == .custom ? "Altro — \(genreName)" : g.rawValue
    }

    /// Prompt tecnico completo per l'AI (NotebookLM).
    func buildPackage() -> String {
        let fixtures = selectedFixtures
        let n = fixtures.count
        var s = "# Richiesta: script QLab 5 per una scaletta luci sincronizzata alla musica\n\n"

        s += "## 1. Traccia audio\n"
        s += "- File: \(audioURL?.lastPathComponent ?? "(nessuna traccia caricata)")\n"
        if let a = analysis {
            s += "- Durata totale: \(QLabTime.format(a.duration)) (\(QLabTime.seconds(a.duration)) s)\n"
            s += "- BPM stimato: \(a.bpm.map { String(format: "%.1f", $0) } ?? "non rilevato")\n"
        } else if let p = player {
            s += "- Durata totale: \(QLabTime.format(p.duration)) (\(QLabTime.seconds(p.duration)) s)\n- BPM stimato: analisi non disponibile\n"
        }

        s += "- Genere musicale: \(genreDescription)\n"
        if let g = genre {
            s += "- Istruzione di stile: calibra velocità dei movimenti, frequenza dei cambi colore, stacchi (blackout) e uso dello strobo sullo stile tipico del genere «\(g == .custom ? genreName : g.rawValue)»: \(g == .custom ? genreName : g.style).\n"
        } else {
            s += "- Istruzione di stile: genere non indicato, deduci lo stile dalla musica (BPM ed energia delle sezioni).\n"
        }

        s += "\n## 2. Cronologia degli eventi musicali\n"
        s += "Tutti i tempi partono da 00:00.00 all'inizio della traccia. Formato `MM:SS.cc` e secondi.\n\n"
        s += "| Tipo | Tempo MM:SS.cc | Secondi | Etichetta / energia |\n|---|---|---|---|\n"
        struct Row { var t: Double; var kind: String; var text: String }
        // Dalla 4.2 l'elenco è quello dei marker (automatici + personalizzati) con le eventuali modifiche dell'utente.
        let rows: [Row] = markers.map {
            let kind: String
            switch $0.kind {
            case .manual: kind = "Marker personalizzato"
            case .section: kind = "Cambio sezione"
            case .peak: kind = "Picco energetico"
            }
            return Row(t: $0.time, kind: kind, text: $0.label)
        }
        if rows.isEmpty { s += "| — | — | — | nessun evento disponibile |\n" }
        for r in rows.sorted(by: { $0.t < $1.t }) {
            s += "| \(r.kind) | \(QLabTime.format(r.t)) | \(QLabTime.seconds(r.t)) | \(r.text) |\n"
        }
        if let a = analysis, let bpm = a.bpm, let first = a.beats.first {
            s += "\nGriglia dei beat: \(String(format: "%.1f", bpm)) BPM, primo beat a \(QLabTime.seconds(first)) s, un beat ogni \(String(format: "%.3f", 60 / bpm)) s.\n"
        }

        s += "\n## 3. Luci coinvolte (N = \(n)): elenco numerato da 1 a \(n)\n"
        if fixtures.isEmpty { s += "Nessuna luce selezionata.\n" }
        for (i, f) in fixtures.enumerated() { s += "\n" + fixtureSection(f, number: i + 1, total: n) }

        let anyMover = fixtures.contains { $0.profile.hasChannel(.pan) || $0.profile.hasChannel(.tilt) }
        let anyDiscrete = fixtures.contains { $0.profile.hasChannel(.colorWheel) || $0.profile.hasChannel(.gobo) || $0.profile.hasChannel(.prism) }
        let anyPrism = fixtures.contains { $0.profile.hasChannel(.prism) }

        s += "\n## 4. Formato di risposta e regole (QLab 5)\n"
        s += "Restituisci **esattamente \(n) script AppleScript per QLab 5**, completamente separati e numerati da 1 a \(n): uno per ciascuna delle \(n) luci elencate sopra, nello stesso ordine, ciascuno in un proprio blocco di codice. "
        s += "Ogni script è preceduto dalla riga di intestazione indicata per quella luce e contiene solo codice, pronto da incollare in uno Script Cue distinto. "
        s += "Non unire le luci in un solo script, non saltarne nessuna. Tieni conto della posizione (Sinistra / Centro / Destra) di ogni luce per effetti coordinati (inseguimenti, specchi, alternanze).\n\n"

        var rules: [String] = []
        rules.append("**Sintassi AppleScript obbligatoria.** Crea ogni cue con `make type \"Light\"` seguito da `set newCue to last item of (selected as list)`. Imposta nome, tempo assoluto dall'inizio della traccia e durata della transizione con `set q name of newCue to \"…\"`, `set pre wait of newCue to <secondi>` e `set duration of newCue to <secondi>`. Scrivi i comandi luce dentro `set command text of newCue to \"ParametroQLab = ValoreIntero\" & return & \"ParametroQLab2 = ValoreIntero2\"`: senza `set light`, senza virgolette attorno al parametro e senza `in X seconds`.")
        rules.append("**Solo numeri interi 0–255.** Tutti i valori sono interi grezzi da `0` a `255`, nelle legende della sezione 3. Nessun decimale, nessun nome di colore, nessuna unità (%, deg, hz, rpm). Usa solo i Parametri QLab presenti nelle tabelle della rispettiva luce.")
        if anyMover {
            rules.append("**Movimento continuo (solo fixture con Pan/Tilt).** Imposta Speed a `0` nel setup iniziale e crea una catena continua: la `duration` di ogni cue di movimento coincide esattamente con l'intervallo fino alla cue di movimento successiva (`next_pre_wait - current_pre_wait`), così la luce non resta mai ferma.")
        }
        var scatti = "**Scatti e dissolvenze.** "
        if anyDiscrete {
            scatti += "Sui canali discreti (Color Wheel, Gobo, Prism) usa sempre cue dedicate con `set duration of newCue to 0.0` allo stesso `pre wait` della cue di movimento, per evitare passaggi lenti su colori o gobo intermedi. "
        }
        scatti += "Sui canali continui (Dimmer, Red, Green, Blue, White e pixel) alterna scatti istantanei (`duration` = 0.0) sui colpi ritmici e dissolvenze fluide (`duration` > 0) sulle transizioni morbide."
        rules.append(scatti)
        var dyn = "**Alta dinamica e contrasto musicale.** Scala dimmer"
        dyn += anyPrism ? ", prisma" : ""
        dyn += " ed escursione dei movimenti sull'energia delle sezioni: Intro e Strofe calme → dimmer `90`–`150`"
        dyn += anyPrism ? ", prisma `0`" : ""
        dyn += ", cambi ampi ogni 3–5 secondi; Ritornelli e Picchi → dimmer `255`"
        dyn += anyPrism ? ", prisma attivo se presente" : ""
        dyn += ", cambi e movimenti ogni 1–2 beat. Inserisci un «respiro» di 1 beat (dimmer `25`–`30`) immediatamente prima dei picchi e dei ritornelli principali, per massimizzare l'impatto dell'ingresso."
        rules.append(dyn)
        rules.append("**Inizio e chiusura.** Inizia a `0.0` con una cue di setup iniziale completo (tutti i parametri usati dalla luce) e chiudi a fine brano con una cue di blackout (dimmer `0`, oppure RGB/RGBW a `0`).")
        for (i, r) in rules.enumerated() { s += "\(i + 1). \(r)\n" }

        s += "\nEsempio della struttura esatta di uno script:\n"
        s += example(for: fixtures.first, total: n)
        return s
    }

    func copyPackage() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(buildPackage(), forType: .string)
        statusMessage = "Pacchetto copiato negli appunti (\(selectedFixtures.count) luci)."
    }

    /// Salva il pacchetto come file di testo.
    func savePackage() {
        let panel = NSSavePanel()
        panel.title = "Salva pacchetto per AI"
        panel.prompt = "Salva"
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Pacchetto QLab - \(audioURL?.deletingPathExtension().lastPathComponent ?? "ArtNet Stage").txt"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try buildPackage().write(to: url, atomically: true, encoding: .utf8)
            statusMessage = "Pacchetto salvato: \(url.lastPathComponent)"
        } catch {
            statusMessage = "Salvataggio non riuscito: \(error.localizedDescription)"
        }
    }
}
