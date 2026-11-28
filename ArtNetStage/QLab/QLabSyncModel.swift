import Foundation
import AppKit
import AVFoundation
import Combine
import UniformTypeIdentifiers

/// Tempo di riproduzione, separato dal modello principale: cambia 60 volte al secondo e deve aggiornare solo
/// la testina e l'orologio, non l'intera scheda (editor di testo compresi).
final class QLabClock: ObservableObject {
    @Published var time: Double = 0
}

enum QLabTransport: Equatable {
    case stopped, playing, paused
}

/// Esito della lettura di uno script per una fixture (mostrato sotto il box dello script).
struct QLabScriptInfo: Equatable {
    var events = 0
    var duration = 0.0
    var warnings: [String] = []
}

/// Stato e logica della scheda QLab: analisi audio, marker, selezione luci, suggerimenti, script, riproduzione
/// e simulazione 3D. Durante la riproduzione i valori calcolati dagli script sostituiscono l'ingresso Art-Net delle
/// sole luci che hanno uno script; allo Stop l'ascolto Art-Net riprende da solo.
final class QLabSyncModel: ObservableObject {

    // Traccia
    @Published private(set) var audioURL: URL?
    @Published private(set) var analysis: AudioAnalysis?
    @Published private(set) var isAnalyzing = false
    @Published var statusMessage: String?
    @Published var markers: [QLabMarker] = []

    // Fixture, prompt, script
    @Published var selected: [UUID] = []
    /// Suggerimenti scritti accanto a ogni luce.
    @Published var hints: [String: String] = [:]
    /// Posizione scelta a mano (se assente vale quella rilevata dalla coordinata X).
    @Published var positions: [String: String] = [:]
    @Published var scripts: [String: String] = [:] {
        didSet { recompile() }
    }
    @Published private(set) var scriptInfo: [UUID: QLabScriptInfo] = [:]

    // Trasporto
    @Published private(set) var transport: QLabTransport = .stopped
    @Published var simulationEnabled = true {
        didSet {
            if simulationEnabled { applyOverride() } else { stage?.setOverride(nil) }
        }
    }
    let clock = QLabClock()

    private weak var patch: PatchManager?
    private weak var stage: StageController?
    private weak var scene: SceneModel?
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var lastTick = Date()
    private var compiled: [UUID: CompiledScript] = [:]
    private var bag = Set<AnyCancellable>()

    init(patch: PatchManager, stage: StageController, scene: SceneModel) {
        self.patch = patch
        self.stage = stage
        self.scene = scene
        patch.$patched
            .receive(on: DispatchQueue.main)
            .sink { [weak self] fixtures in
                guard let self else { return }
                let ids = Set(fixtures.map { $0.id })
                let pruned = self.selected.filter { ids.contains($0) }
                if pruned != self.selected { self.selected = pruned }
                self.recompile()
            }
            .store(in: &bag)
    }

    deinit { timer?.invalidate() }

    // MARK: - Dati del progetto

    var projectData: QLabProjectData {
        QLabProjectData(audioPath: audioURL?.path, markers: markers, selected: selected, hints: hints, positions: positions, scripts: scripts)
    }

    /// Ripristina i dati dal file di scena. Passando nil (file senza QLab) la scheda torna vuota.
    func load(_ data: QLabProjectData?) {
        stopPlayback()
        markers = data?.markers ?? []
        selected = data?.selected ?? []
        hints = data?.hints ?? [:]
        positions = data?.positions ?? [:]
        scripts = data?.scripts ?? [:]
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
        recompile()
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
                case .success(let a): self.analysis = a
                case .failure(let e): self.statusMessage = "Analisi non riuscita: \(e.localizedDescription)"
                }
            }
        }
    }

    /// Durata mostrata: traccia, oppure fine degli script se non c'è audio.
    var duration: Double {
        if let p = player { return p.duration }
        return max(compiled.values.map { $0.duration }.max() ?? 0, 1)
    }

    var canPlay: Bool { player != nil || !compiled.isEmpty }

    // MARK: - Marker

    func addMarker(at time: Double, label: String? = nil) {
        let n = markers.count + 1
        markers.append(QLabMarker(time: max(time, 0), label: label ?? "Marker \(n)"))
        markers.sort { $0.time < $1.time }
    }

    func removeMarker(_ id: UUID) { markers.removeAll { $0.id == id } }

    func setMarkerTime(_ id: UUID, _ time: Double) {
        guard let i = markers.firstIndex(where: { $0.id == id }) else { return }
        markers[i].time = max(time, 0)
        markers.sort { $0.time < $1.time }
    }

    // MARK: - Fixture

    func isSelected(_ id: UUID) -> Bool { selected.contains(id) }

    func setSelected(_ id: UUID, _ on: Bool) {
        if on, !selected.contains(id) {
            // Ordine = ordine della Catena.
            let order = (patch?.patched ?? []).map { $0.id }
            selected.append(id)
            selected.sort { (order.firstIndex(of: $0) ?? 0) < (order.firstIndex(of: $1) ?? 0) }
        } else if !on {
            selected.removeAll { $0 == id }
        }
    }

    // MARK: - Posizione rispetto al soggetto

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

    var selectedFixtures: [PatchedFixture] {
        (patch?.patched ?? []).filter { selected.contains($0.id) }
    }

    // MARK: - Script

    private func recompile() {
        guard let patch else { return }
        var out: [UUID: CompiledScript] = [:]
        var info: [UUID: QLabScriptInfo] = [:]
        for f in patch.patched {
            let text = scripts[f.id.uuidString] ?? ""
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let c = CompiledScript.compile(QLabScriptParser.parse(text), profile: f.profile)
            out[f.id] = c
            info[f.id] = QLabScriptInfo(events: c.eventCount, duration: c.duration, warnings: c.warnings)
        }
        compiled = out
        if info != scriptInfo { scriptInfo = info }
        if transport != .stopped { applyOverride() }
    }

    // MARK: - Trasporto

    func play() {
        guard canPlay else { return }
        if transport == .playing { return }
        if let p = player {
            if p.currentTime >= p.duration - 0.05 { p.currentTime = 0; clock.time = 0 }
            p.play()
        }
        transport = .playing
        lastTick = Date()
        startTimer()
        applyOverride()
    }

    func pause() {
        guard transport == .playing else { return }
        player?.pause()
        timer?.invalidate()
        timer = nil
        transport = .paused
        applyOverride()
    }

    func togglePlay() { transport == .playing ? pause() : play() }

    /// Stop: testina a 0 e ripristino immediato dell'ingresso Art-Net.
    func stop() { stopPlayback() }

    private func stopPlayback() {
        player?.stop()
        player?.currentTime = 0
        timer?.invalidate()
        timer = nil
        transport = .stopped
        clock.time = 0
        stage?.setOverride(nil)
    }

    func seek(to time: Double) {
        let t = min(max(time, 0), duration)
        player?.currentTime = t
        clock.time = t
        lastTick = Date()
        if transport != .stopped { applyOverride() }
    }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let now = Date()
        let dt = now.timeIntervalSince(lastTick)
        lastTick = now
        if let p = player {
            clock.time = p.currentTime
            if !p.isPlaying {                       // fine traccia
                stopPlayback()
                return
            }
        } else {
            clock.time += dt
            if clock.time >= duration {
                stopPlayback()
                return
            }
        }
        applyOverride()
    }

    /// Valori dei canali di ogni luce con uno script all'istante corrente → viewport 3D.
    private func applyOverride() {
        guard simulationEnabled, transport != .stopped, !compiled.isEmpty else {
            stage?.setOverride(nil)
            return
        }
        let t = clock.time
        var frames: [UUID: [UInt8]] = [:]
        for (id, c) in compiled { frames[id] = c.frame(at: t) }
        stage?.setOverride(frames)
    }

    // MARK: - Pacchetto per NotebookLM

    private func channelLabel(_ index: Int) -> String { "CH \(index + 1)" }

    private func fixtureSection(_ f: PatchedFixture, number: Int) -> String {
        let p = f.profile
        var s = "### Fixture \(number): \(f.label) — \(p.modelName) (\(p.type.rawValue))\n"
        s += "- Universo \(f.universe), indirizzo DMX \(f.startAddress)–\(f.endAddress) (\(p.channelCount) canali)\n"
        s += "- Posizione rispetto al soggetto: **\(position(of: f).rawValue)**\n"
        s += "- Intestazione obbligatoria dello script: `=== SCRIPT \(number) di \(selectedFixtures.count) · \(f.label) (\(position(of: f).rawValue)) ===`\n\n"
        s += "| Canale | DMX | Funzione | Parametro QLab |\n|---|---|---|---|\n"
        for (i, ch) in p.channels.enumerated() {
            let param = (ch.qlabParam ?? "").isEmpty ? "— (non mappato)" : "`\(ch.qlabParam!)`"
            s += "| \(channelLabel(i)) | \(f.startAddress + i) | \(ch.role.label)\(ch.name.isEmpty ? "" : " (\(ch.name))") | \(param) |\n"
        }
        s += "\nIntervalli e unità dei valori per questa luce:\n"
        s += "- Valori normali: numero DMX 0–255. Percentuale: `50%`.\n"
        if p.hasTilt {
            if p.panRange > 0 { s += "- Pan: 0–255 = 0–\(Int(p.panRange))° (centro 128 = \(Int(p.panRange / 2))°); si può scrivere `90deg`.\n" }
            if p.tiltRange > 0 { s += "- Tilt: 0–255 = 0–\(Int(p.tiltRange))° (centro 128); si può scrivere `45deg`.\n" }
        }
        if p.colorMode == .wheel || p.hasChannel(.colorWheel) {
            if let wheel = p.channels.first(where: { $0.role == .colorWheel }), !wheel.wheelSlots.isEmpty {
                s += "- Ruota colori (scrivere il nome tra virgolette o il valore DMX):\n"
                for slot in wheel.wheelSlots.sorted(by: { $0.from < $1.from }) {
                    s += "  - \"\(slot.name)\": DMX \(slot.from)–\(slot.to)\n"
                }
            }
        }
        if p.hasChannel(.strobe) {
            s += "- Strobo: spento/shutter aperto = DMX \(p.strobeOffFrom)–\(p.strobeOffTo) (scrivere `open`); attivo = DMX \(p.strobeActiveFrom)–\(p.strobeActiveTo), da \(String(format: "%.0f", FixtureProfile.strobeMinHz)) Hz a \(String(format: "%.0f", p.strobeMaxHz)) Hz in modo proporzionale (scrivere ad esempio `8hz`).\n"
        }
        if p.hasChannel(.prism) {
            s += "- Prisma (\(p.prismFacets) facce), 3 intervalli: spento DMX \(p.prismOffFrom)–\(p.prismOffTo) (`off`); fisso DMX \(p.prismStaticFrom)–\(p.prismStaticTo) (`static`); rotazione DMX \(p.prismRotFrom)–\(p.prismRotTo) da \(String(format: "%g", p.prismMinRPM)) a \(String(format: "%g", p.prismMaxRPM)) RPM (`30rpm`).\n"
        }
        if p.hasChannel(.prismRotation) {
            s += "- Rotazione prisma (canale dedicato): 0 = ferma, 1–255 = da \(String(format: "%g", p.prismMinRPM)) a \(String(format: "%g", p.prismMaxRPM)) RPM (`30rpm`).\n"
        }
        if p.hasChannel(.gobo), !p.gobos.isEmpty {
            s += "- Gobo:\n"
            for g in p.gobos { s += "  - \"\(g.name)\": DMX \(g.from)–\(g.to)\n" }
        }
        let layout = p.pixelLayout
        if !layout.isEmpty {
            s += "- Barra multi-pixel: \(layout.count) LED; il LED n usa il canale n di ogni colore (Pixel 1 … Pixel \(layout.count)).\n"
        }
        let userHint = (hints[f.id.uuidString] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        s += "\nSuggerimenti per questa luce:\n> \(userHint.isEmpty ? "(nessuna indicazione: proponi un disegno luci coerente con la musica e con la posizione \(position(of: f).rawValue))" : userHint.replacingOccurrences(of: "\n", with: "\n> "))\n"
        return s
    }

    /// Prompt tecnico completo per NotebookLM.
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
        s += "\n## 2. Cronologia degli eventi musicali\n"
        s += "Tutti i tempi partono da 00:00.00 all'inizio della traccia. Formato `MM:SS.cc` e secondi.\n\n"
        s += "| Tipo | Tempo MM:SS.cc | Secondi | Etichetta / energia |\n|---|---|---|---|\n"
        struct Row { var t: Double; var kind: String; var text: String }
        var rows: [Row] = markers.map { Row(t: $0.time, kind: "Marker manuale", text: $0.label) }
        if let a = analysis {
            rows += a.sections.map { Row(t: $0.start, kind: "Cambio sezione", text: "\($0.label) (energia \(String(format: "%.2f", $0.level)))") }
            rows += a.peaks.map { Row(t: $0.time, kind: "Picco energetico", text: "energia \(String(format: "%.2f", $0.energy))") }
        }
        if rows.isEmpty { s += "| — | — | — | nessun evento disponibile |\n" }
        for r in rows.sorted(by: { $0.t < $1.t }) {
            s += "| \(r.kind) | \(QLabTime.format(r.t)) | \(QLabTime.seconds(r.t)) | \(r.text) |\n"
        }
        if let a = analysis, let bpm = a.bpm, let first = a.beats.first {
            s += "\nGriglia dei beat: \(String(format: "%.1f", bpm)) BPM, primo beat a \(QLabTime.seconds(first)) s, un beat ogni \(String(format: "%.3f", 60 / bpm)) s.\n"
        }

        s += "\n## 3. Luci coinvolte (N = \(n)): elenco numerato da 1 a \(n)\n"
        if fixtures.isEmpty { s += "Nessuna fixture selezionata.\n" }
        for (i, f) in fixtures.enumerated() { s += "\n" + fixtureSection(f, number: i + 1) }

        s += "\n## 4. Formato di risposta richiesto (rigoroso)\n"
        s += "Restituisci **esattamente \(n) script AppleScript per QLab 5**, completamente separati e numerati da 1 a \(n): uno per ciascuna delle \(n) luci elencate sopra, nello stesso ordine, ciascuno in un proprio blocco di codice. "
        s += "Ogni script deve essere preceduto dalla riga di intestazione indicata per quella luce (`=== SCRIPT <numero> di \(n) · <nome luce> (<posizione>) ===`) e contenere solo codice, pronto da incollare in uno Script Cue distinto. "
        s += "Non unire le luci in un solo script, non saltarne nessuna, non aggiungere altro testo dentro i blocchi. Tieni conto della posizione (Sinistra / Centro / Destra) di ogni luce per costruire effetti coordinati (inseguimenti, specchi, alternanze).\n\n"
        s += "Regole per ogni script:\n"
        s += "1. Usa solo i **Parametri QLab** della tabella della luce e i valori nelle unità indicate (numero DMX, `%`, `deg`, `hz`, `rpm`, nome della ruota colori tra virgolette).\n"
        s += "2. I tempi sono assoluti dall'inizio della traccia: prima di ogni comando scrivi `set pre wait of newCue to <secondi>` (oppure `delay <secondi>` relativo al comando precedente).\n"
        s += "3. Per ogni variazione crea un cue Light e scrivi il comando in `command text`, nella forma `set light \"<Parametro QLab>\" to <valore> in <secondi> seconds` (la parte `in … seconds` è la durata della transizione; omettila per uno scatto).\n"
        s += "4. Inizia con un blocco che porta la luce nello stato iniziale (dimmer, colore, posizione) e termina con un blocco di chiusura (dimmer a 0 oppure stato finale richiesto).\n"
        s += "5. Sincronizza i cambi con i tempi della sezione 2 (marker, cambi sezione, picchi e beat); per movimenti lenti usa transizioni lunghe, per colpi ritmici scatti sul beat.\n"
        s += "6. Non inventare parametri non presenti in tabella.\n\n"
        s += "Esempio di struttura di un blocco:\n```applescript\n"
        let exParam = fixtures.first?.profile.channels.compactMap { ($0.qlabParam ?? "").isEmpty ? nil : $0.qlabParam }.first ?? "Beam.dimmer"
        s += "-- === SCRIPT 1 di \(n) · \(fixtures.first?.label ?? "Luce") (\(fixtures.first.map { position(of: $0).rawValue } ?? "Centro")) ===\n"
        s += "tell application id \"com.figure53.QLab.5\" to tell front workspace\n"
        s += "    make type \"Light\"\n"
        s += "    set newCue to last item of (selected as list)\n"
        s += "    set pre wait of newCue to 12.5\n"
        s += "    set command text of newCue to \"set light \\\"\(exParam)\\\" to 255 in 2 seconds\"\n"
        s += "end tell\n```\n"
        return s
    }

    func copyPackage() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(buildPackage(), forType: .string)
        statusMessage = "Pacchetto copiato negli appunti (\(selectedFixtures.count) luci)."
    }

    // MARK: - Script: copia ed esportazione

    func copyScript(for id: UUID) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(scripts[id.uuidString] ?? "", forType: .string)
        statusMessage = "Script copiato negli appunti."
    }

    private final class FormatChooser: NSObject {
        let panel: NSSavePanel
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        let name: String
        static let formats: [(title: String, ext: String)] = [
            ("Testo (.txt)", "txt"), ("AppleScript (.applescript)", "applescript"), ("Script compilato macOS (.scpt)", "scpt")
        ]
        init(panel: NSSavePanel, name: String) {
            self.panel = panel
            self.name = name
            super.init()
            popup.addItems(withTitles: Self.formats.map { $0.title })
            popup.target = self
            popup.action = #selector(changed)
            popup.sizeToFit()
            changed()
        }
        var ext: String { Self.formats[max(popup.indexOfSelectedItem, 0)].ext }
        @objc func changed() {
            if let type = UTType(filenameExtension: ext) { panel.allowedContentTypes = [type] }
            panel.nameFieldStringValue = "\(name).\(ext)"
        }
    }

    /// Salva lo script come testo (`.txt` / `.applescript`) o compilato (`.scpt`, con `osacompile`).
    func exportScript(for fixture: PatchedFixture) {
        let source = scripts[fixture.id.uuidString] ?? ""
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            statusMessage = "Lo script di «\(fixture.label)» è vuoto."
            return
        }
        let panel = NSSavePanel()
        panel.title = "Esporta script QLab"
        panel.prompt = "Esporta"
        panel.canCreateDirectories = true
        let safe = fixture.label.replacingOccurrences(of: "/", with: "-")
        let chooser = FormatChooser(panel: panel, name: "QLab - \(safe)")
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 36))
        let label = NSTextField(labelWithString: "Formato:")
        label.frame = NSRect(x: 8, y: 8, width: 60, height: 20)
        chooser.popup.frame = NSRect(x: 72, y: 5, width: 240, height: 26)
        accessory.addSubview(label)
        accessory.addSubview(chooser.popup)
        panel.accessoryView = accessory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let ext = chooser.ext
        do {
            if ext == "scpt" {
                try compileScript(source, to: url)
            } else {
                try source.write(to: url, atomically: true, encoding: .utf8)
            }
            statusMessage = "Script esportato: \(url.lastPathComponent)"
        } catch {
            statusMessage = "Esportazione non riuscita: \(error.localizedDescription)"
        }
    }

    private struct ExportError: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    /// Compila con `osacompile` (nessun QLab necessario: serve solo la sintassi AppleScript valida).
    private func compileScript(_ source: String, to url: URL) throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("artnetstage-\(UUID().uuidString).applescript")
        try source.write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
        process.arguments = ["-o", url.path, tmp.path]
        let err = Pipe()
        process.standardError = err
        process.standardOutput = Pipe()
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let text = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw ExportError(message: text.isEmpty ? "osacompile ha restituito l'errore \(process.terminationStatus)." : text)
        }
    }
}
