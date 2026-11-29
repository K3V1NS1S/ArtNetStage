import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Colori dei marker (v4.2): automatici = ciano / azzurro elettrico, personalizzati = giallo ambra / oro.
enum QLabPalette {
    static let automatic = Color(red: 0.0, green: 0.85, blue: 1.0)
    static let custom = Color(red: 1.0, green: 0.75, blue: 0.0)
    static func color(for kind: QLabMarker.Kind) -> Color { kind.isAutomatic ? automatic : custom }
}

/// Toglie il focus da un eventuale campo di testo: serve perché ⌫ / Canc, dopo un click su un marker della
/// forma d'onda, eliminino il marker e non cancellino lettere in un campo rimasto attivo.
private func resignTextFocus() {
    if NSApp.keyWindow?.firstResponder is NSText { NSApp.keyWindow?.makeFirstResponder(nil) }
}

/// Scheda «QLab» (v4.2): A) audio, forma d'onda con zoom e marker, genere; B) luci con posizione e suggerimenti;
/// C) pacchetto per l'AI. La scheda usa tutta la finestra; l'anteprima 3D si richiama con il pulsante in alto.
struct QLabSyncView: View {
    @ObservedObject var model: QLabSyncModel
    @Binding var show3D: Bool
    @EnvironmentObject var patch: PatchManager
    @EnvironmentObject var scene: SceneModel
    @Environment(\.sectionTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                topBar
                QLabAudioBox(model: model)
                fixturesBox
                packageBox
                if let message = model.statusMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Text(show3D
                 ? "Anteprima 3D accanto al pannello: la luce reale arriva da QLab 5 via Art-Net."
                 : "Scheda a tutta finestra: la viewport 3D è nascosta e il rendering è in pausa.")
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button { show3D.toggle() } label: {
                Label(show3D ? "Nascondi 3D" : "Mostra anteprima 3D",
                      systemImage: show3D ? "rectangle.expand.vertical" : "cube.transparent")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(GlassButtonStyle(prominent: show3D))
            .controlSize(.small)
            .help(show3D ? "Torna al layout a tutta finestra" : "Affianca la viewport 3D per vedere la simulazione mentre QLab riproduce gli script")
        }
    }

    // MARK: B — Fixture

    /// Gruppi di luci che condividono universo e indirizzo di partenza.
    private var sharedKeys: Set<String> {
        var counts: [String: Int] = [:]
        for f in patch.patched { counts["\(f.universe):\(f.startAddress)", default: 0] += 1 }
        return Set(counts.filter { $0.value > 1 }.keys)
    }

    private var fixturesBox: some View {
        GroupBox(label: Label("B · Luci coinvolte", systemImage: "lightbulb.led.fill")) {
            VStack(alignment: .leading, spacing: 8) {
                if patch.patched.isEmpty {
                    Text("Nessuna luce in Catena. Aggiungi le luci nella scheda Catena.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    HStack(spacing: 10) {
                        Text("\(model.selected.count) di \(patch.patched.count) luci incluse")
                            .font(.callout.weight(.semibold))
                        Spacer()
                        Button("Tutte") { model.selected = patch.patched.map { $0.id } }
                            .disabled(model.selected.count == patch.patched.count)
                        Button("Nessuna") { model.selected = [] }
                            .disabled(model.selected.isEmpty)
                    }
                    .buttonStyle(GlassButtonStyle())
                    .controlSize(.small)
                    Text("Spunta solo le luci da programmare: il pacchetto contiene esattamente un blocco e un script per ogni luce spuntata. La posizione (Sinistra / Centro / Destra) è rilevata dalla coordinata X rispetto al soggetto (manichino o Kevin, altrimenti il centro del palco), come le scritte SINISTRA / DESTRA sul pavimento 3D, e si cambia con la pillola. Con più proiettori sullo stesso indirizzo DMX spunta una sola luce «Master».")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let shared = sharedKeys
                ForEach(patch.patched) { f in
                    QLabLightRow(model: model, fixture: f, sharedAddress: shared.contains("\(f.universe):\(f.startAddress)"))
                    Divider().opacity(0.4)
                }
            }
            .padding(6)
        }
    }

    // MARK: C — Pacchetto

    private var packageBox: some View {
        GroupBox(label: Label("C · Pacchetto per l'AI", systemImage: "doc.on.clipboard")) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Durata, BPM, genere, marker (automatici e personalizzati); per ciascuna delle \(model.selected.count) luci coinvolte nome, posizione, Parametri QLab, legenda dei valori 0–255 e suggerimenti; regole e un esempio per ottenere \(model.selected.count) script AppleScript QLab 5 separati e numerati.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button { model.copyPackage() } label: {
                        Label("Copia Pacchetto per AI", systemImage: "doc.on.clipboard.fill")
                            .font(.callout.weight(.semibold))
                    }
                    Button { model.savePackage() } label: {
                        Label("Salva Pacchetto .txt", systemImage: "square.and.arrow.down")
                            .font(.callout.weight(.semibold))
                    }
                    Spacer()
                }
                .disabled(model.selected.isEmpty)
                if model.selected.isEmpty {
                    Text("Includi almeno una luce nella sezione B.")
                        .font(.caption2)
                        .foregroundColor(.orange)
                }
                if model.genre == nil {
                    Text("Suggerimento: scegli il genere musicale nella sezione A, così l'AI calibra movimenti, colori e strobo.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Text("Incolla il testo nell'AI, poi incolla ciascuno script ricevuto in uno Script Cue di QLab 5. L'anteprima si vede nello Stage 3D (pulsante «Mostra anteprima 3D») quando QLab invia l'Art-Net tramite la rete virtuale (scheda Rete).")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        }
    }
}

// MARK: - Sezione A: audio, forma d'onda, marker

/// Contiene lo stato della finestra di visualizzazione (zoom e inizio): ogni gesto della rotellina o del pizzico
/// aggiorna solo questa vista, non l'intera scheda.
struct QLabAudioBox: View {
    @ObservedObject var model: QLabSyncModel
    @Environment(\.sectionTheme) private var theme
    @Environment(\.panelActive) private var panelActive

    @State private var markerMode = false
    @State private var zoom: Double = 1            // 1 = traccia intera
    @State private var start: Double = 0           // secondi all'estremo sinistro
    @State private var follow = true
    @State private var filter: MarkerFilter = .all
    @State private var isAudioDropTargeted = false      // trascinamento sopra la card
    @State private var isWaveDropTargeted = false       // trascinamento sopra la waveform

    private static let audioExtensions: Set<String> = ["wav", "mp3", "aif", "aiff", "m4a", "aac", "caf"]

    enum MarkerFilter: String, CaseIterable, Identifiable {
        case all = "Tutti", automatic = "Automatici", custom = "Personalizzati"
        var id: String { rawValue }
    }

    // Zoom massimo: finestra minima di 0,4 s (≈ 3 ms per pixel su un pannello largo).
    private static let minSpan = 0.4
    private var duration: Double { model.duration }
    private var maxZoom: Double { max(duration / Self.minSpan, 1) }
    private var span: Double { duration > 0 ? duration / zoom : 1 }

    var body: some View {
        GroupBox(label: Label("A · Traccia audio, forma d'onda e marker", systemImage: "waveform")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button { model.importAudio() } label: { Label("Importa traccia…", systemImage: "square.and.arrow.down") }
                    if model.audioURL != nil {
                        Button { model.clearAudio() } label: { Label("Rimuovi audio", systemImage: "xmark.circle") }
                            .help("Ferma la riproduzione, svuota analisi e waveform e toglie i marker automatici (i personalizzati restano)")
                    }
                    if model.isAnalyzing {
                        ProgressView().controlSize(.small)
                        Text("Analisi in corso…").font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                }
                metadataRow
                transport
                zoomControls

                WaveformPanel(
                    model: model,
                    clock: model.clock,
                    duration: duration,
                    zoom: zoom,
                    start: start,
                    accent: theme.accent,
                    markerMode: markerMode,
                    enabled: panelActive,
                    onSeek: { model.seek(to: $0) },
                    onZoom: { factor, anchor in zoomBy(factor, anchor: anchor) },
                    onPan: { seconds in pan(by: seconds) }
                )
                .frame(height: 240)
                .overlay(dropOverlay(visible: isWaveDropTargeted))
                .onDrop(of: [.fileURL], isTargeted: $isWaveDropTargeted, perform: handleDrop)

                if duration > 0 {
                    WaveformNavigator(duration: duration, markers: model.markers, start: start, span: span) { s in
                        start = clampedStart(s)
                    }
                    .frame(maxWidth: .infinity)
                    .opacity(zoom > 1.001 ? 1 : 0.45)
                }

                HStack(spacing: 10) {
                    Toggle(isOn: $markerMode) { Text("Click sulla forma d'onda = nuovo marker").font(.caption) }
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(helpText)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let a = model.analysis { analysisSummary(a) }
                markersList
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
        .overlay(dropOverlay(visible: isAudioDropTargeted && !isWaveDropTargeted))
        .onDrop(of: [.fileURL], isTargeted: $isAudioDropTargeted, perform: handleDrop)
        .onChange(of: model.duration) { _ in zoom = 1; start = 0 }
        .onReceive(model.clock.$time) { t in
            // Segue la testina durante la riproduzione (solo se zoomata e se la testina esce dalla finestra).
            guard follow, zoom > 1.001, model.transport == .playing else { return }
            if t > start + span * 0.94 || t < start { start = clampedStart(t - span * 0.08) }
        }
    }

    /// Feedback del trascinamento: bordo nel colore della sezione e scritta.
    @ViewBuilder
    private func dropOverlay(visible: Bool) -> some View {
        if visible {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.accent.opacity(0.18))
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.accent, lineWidth: 2.5)
                Label("Rilascia qui la traccia audio", systemImage: "waveform.badge.plus")
                    .font(.callout.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(theme.accent.opacity(0.9)))
            }
            .allowsHitTesting(false)
        }
    }

    /// Carica e analizza il file rilasciato, come «Importa traccia…».
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let id = UTType.fileURL.identifier
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(id) }) else { return false }
        let model = self.model
        let allowed = Self.audioExtensions
        provider.loadItem(forTypeIdentifier: id, options: nil) { item, _ in
            var url: URL?
            if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
            else if let u = item as? URL { url = u }
            DispatchQueue.main.async {
                guard let url, allowed.contains(url.pathExtension.lowercased()) else {
                    model.statusMessage = "Formato non supportato: trascina un file WAV, MP3, AIFF, M4A o AAC."
                    return
                }
                model.loadAudio(url: url)
            }
        }
        return true
    }

    private var helpText: String {
        markerMode
            ? "Modalità marker: ogni click aggiunge un marker personalizzato al punto cliccato."
            : "Click o trascinamento: sposta la testina. Rotellina / due dita: scorre a destra e sinistra · ⌘ o ⌥ + rotellina, o pizzico: zoom · trascina un marker per spostarlo · click su un marker lo seleziona (⌫ / Canc lo elimina) · doppio click: rinomina e modifica il tempo."
    }

    // MARK: Metadati e genere

    private var metadataRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    fileNameText
                    Spacer(minLength: 8)
                    genrePicker
                }
                VStack(alignment: .leading, spacing: 6) {
                    fileNameText
                    genrePicker
                }
            }
            if model.genre == .custom {
                BufferedTextField("Descrivi il genere (es. Swing, Metal sinfonico, Cumbia…)", text: $model.customGenre)
                    .textFieldStyle(.glass)
            }
        }
    }

    private var fileNameText: some View {
        Group {
            if let url = model.audioURL {
                Text(url.lastPathComponent)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text("Formati: WAV, MP3, AIFF, M4A, AAC: importa o trascina il file qui. L'analisi avviene tutta in locale.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var genrePicker: some View {
        HStack(spacing: 6) {
            Text("Genere").font(.caption.bold())
            Picker("Genere musicale", selection: $model.genre) {
                Text("Non indicato").tag(QLabGenre?.none)
                ForEach(QLabGenre.allCases) { g in
                    Text(g.rawValue).tag(QLabGenre?.some(g))
                }
            }
            .labelsHidden()
            .frame(width: 230)
            .help("Il genere entra nel pacchetto per l'AI: guida velocità dei movimenti, cambi colore, stacchi e strobo")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var transport: some View {
        HStack(spacing: 8) {
            Button { model.togglePlay() } label: {
                Image(systemName: model.transport == .playing ? "pause.fill" : "play.fill")
            }
            .disabled(!model.canPlay)
            .help(model.transport == .playing ? "Pausa" : "Play: riproduce la base musicale")
            Button { model.stop() } label: { Image(systemName: "stop.fill") }
                .disabled(model.transport == .stopped)
                .help("Stop: testina a 00:00.00")
            Button { model.addMarker(at: model.clock.time); revealSelected() } label: { Label("Marker qui", systemImage: "mappin.and.ellipse") }
                .disabled(!model.canPlay)
                .help("Aggiunge un marker personalizzato alla posizione della testina (anche durante l'ascolto)")
            Spacer()
            ClockLabel(clock: model.clock, duration: model.duration)
        }
        .controlSize(.regular)
    }

    // MARK: Zoom e scorrimento

    private var zoomSlider: Binding<Double> {
        Binding(
            get: { maxZoom > 1 ? log(zoom) / log(maxZoom) : 0 },
            set: { v in
                let target = pow(maxZoom, min(max(v, 0), 1))
                zoomBy(target / zoom, anchor: 0.5)
            }
        )
    }

    private var zoomControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                zoomOutButton
                zoomSliderView.frame(minWidth: 140, maxWidth: 320)
                zoomInButton
                zoomLabelText
                resetZoomButton
                followToggle
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    zoomOutButton
                    zoomSliderView
                    zoomInButton
                }
                HStack(spacing: 8) {
                    zoomLabelText
                    Spacer(minLength: 0)
                    resetZoomButton
                    followToggle
                }
            }
        }
        .buttonStyle(GlassButtonStyle())
        .controlSize(.small)
    }

    private var zoomOutButton: some View {
        Button { zoomBy(1 / 1.6, anchor: 0.5) } label: { Image(systemName: "minus.magnifyingglass") }
            .disabled(zoom <= 1.001)
            .help("Zoom indietro")
    }

    private var zoomInButton: some View {
        Button { zoomBy(1.6, anchor: 0.5) } label: { Image(systemName: "plus.magnifyingglass") }
            .disabled(zoom >= maxZoom - 0.001)
            .help("Zoom avanti")
    }

    private var zoomSliderView: some View {
        Slider(value: zoomSlider, in: 0...1)
            .disabled(duration <= 0)
    }

    private var zoomLabelText: some View {
        Text(zoomLabel)
            .font(.system(.caption, design: .monospaced))
            .foregroundColor(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private var resetZoomButton: some View {
        Button("1×") { zoom = 1; start = 0 }
            .disabled(zoom <= 1.001)
            .help("Vista intera della traccia")
    }

    private var followToggle: some View {
        Toggle("Segui testina", isOn: $follow)
            .toggleStyle(.checkbox)
            .font(.caption)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    private var zoomLabel: String {
        guard duration > 0 else { return "—" }
        return String(format: "×%.1f · %@ visibili", zoom, span >= 10 ? String(format: "%.0f s", span) : String(format: "%.2f s", span))
    }

    private func clampedStart(_ s: Double) -> Double { min(max(s, 0), max(duration - span, 0)) }

    /// `anchor` = posizione orizzontale (0…1) che resta ferma durante lo zoom.
    private func zoomBy(_ factor: Double, anchor: Double) {
        guard duration > 0, factor.isFinite, factor > 0 else { return }
        let oldSpan = span
        let anchorTime = start + anchor * oldSpan
        zoom = min(max(zoom * factor, 1), maxZoom)
        start = clampedStart(anchorTime - anchor * span)
    }

    private func pan(by seconds: Double) {
        guard zoom > 1.001, seconds.isFinite else { return }
        start = clampedStart(start + seconds)
    }

    /// Porta in vista un istante (senza cambiare lo zoom).
    private func reveal(_ t: Double) {
        guard zoom > 1.001 else { return }
        if t < start || t > start + span { start = clampedStart(t - span / 2) }
    }

    private func revealSelected() {
        if let id = model.selectedMarkerID, let m = model.markers.first(where: { $0.id == id }) { reveal(m.time) }
    }

    // MARK: Riepilogo analisi e marker

    private func analysisSummary(_ a: AudioAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10, alignment: .leading)], alignment: .leading, spacing: 8) {
                stat("Durata", QLabTime.format(a.duration))
                stat("BPM stimato", a.bpm.map { String(format: "%.1f", $0) } ?? "—")
                stat("Beat", "\(a.beats.count)")
                stat("Marker auto", "\(model.markers.filter { $0.kind.isAutomatic }.count)")
                stat("Personalizzati", "\(model.markers.filter { !$0.kind.isAutomatic }.count)")
            }
            Button { model.restoreAutomaticMarkers() } label: { Label("Rileva di nuovo", systemImage: "arrow.counterclockwise") }
                .buttonStyle(GlassButtonStyle())
                .controlSize(.small)
                .help("Ricrea i marker automatici (sezioni e picchi) dall'analisi: elimina quelli automatici attuali, anche modificati. I personalizzati restano.")
        }
        .font(.callout)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption2).foregroundColor(.secondary)
            Text(value).font(.system(.callout, design: .monospaced).weight(.semibold))
        }
    }

    private var filteredMarkers: [QLabMarker] {
        switch filter {
        case .all: return model.markers
        case .automatic: return model.markers.filter { $0.kind.isAutomatic }
        case .custom: return model.markers.filter { !$0.kind.isAutomatic }
        }
    }

    private var markersList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    markersTitle
                    Spacer(minLength: 8)
                    filterPicker.frame(width: 280)
                }
                VStack(alignment: .leading, spacing: 6) {
                    markersTitle
                    filterPicker
                }
            }
            let rows = filteredMarkers
            if rows.isEmpty {
                Text("Nessun marker. Aggiungine durante l'ascolto, con «Marker qui», o cliccando sulla forma d'onda in modalità marker.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(rows) { m in
                            QLabMarkerRow(model: model, marker: m) { t in
                                model.seek(to: t)
                                reveal(t)
                            }
                        }
                    }
                    .padding(.trailing, 6)
                }
                .frame(maxHeight: 300)
            }
        }
    }

    private var markersTitle: some View {
        HStack(spacing: 10) {
            Text("Marker (\(model.markers.count))").font(.caption.bold())
            legendDot(QLabPalette.automatic, "automatici")
            legendDot(QLabPalette.custom, "personalizzati")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var filterPicker: some View {
        Picker("", selection: $filter) {
            ForEach(MarkerFilter.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private func legendDot(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.caption2).foregroundColor(.secondary)
        }
    }
}

// MARK: - Orologio

struct ClockLabel: View {
    @ObservedObject var clock: QLabClock
    let duration: Double

    var body: some View {
        Text("\(QLabTime.format(clock.time)) / \(QLabTime.format(duration))")
            .font(.system(.callout, design: .monospaced).weight(.semibold))
            .monospacedDigit()
    }
}

// MARK: - Riga marker

/// Riga di un marker (automatico o personalizzato): selezione, vai a, tempo e etichetta modificabili, cestino.
struct QLabMarkerRow: View {
    @ObservedObject var model: QLabSyncModel
    let marker: QLabMarker
    var onSeek: (Double) -> Void

    private var color: Color { QLabPalette.color(for: marker.kind) }
    private var selected: Bool { model.selectedMarkerID == marker.id }

    var body: some View {
        HStack(spacing: 6) {
            Button { model.selectedMarkerID = marker.id; onSeek(marker.time) } label: {
                Image(systemName: "arrow.right.to.line")
            }
            .buttonStyle(.plain)
            .help("Vai al marker (lo seleziona)")
            Circle().fill(color).frame(width: 9, height: 9)
                .help(marker.kind.title)
            BufferedTextField("MM:SS.cc", text: Binding(
                get: { QLabTime.format(marker.time) },
                set: { if let t = QLabTime.parse($0) { model.setMarkerTime(marker.id, t) } }
            ), debounce: nil)
            .textFieldStyle(.glass)
            .font(.system(.caption, design: .monospaced))
            .frame(width: 92)
            BufferedTextField("Etichetta (es. Assolo, Ritornello 1)", text: Binding(
                get: { marker.label },
                set: { model.setMarkerLabel(marker.id, $0) }
            ))
            .textFieldStyle(.glass)
            Text("\(QLabTime.seconds(marker.time)) s")
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(width: 66, alignment: .trailing)
            Button { model.removeMarker(marker.id) } label: {
                Image(systemName: "trash").foregroundColor(Color.red.opacity(0.8))
            }
            .buttonStyle(.plain)
            .help("Elimina marker")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? color.opacity(0.18) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(selected ? color.opacity(0.8) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { model.selectedMarkerID = marker.id }
    }
}

// MARK: - Card di una fixture

/// Riga di una luce nella sezione B: coinvolgimento, nome e DMX, posizione a pillola e suggerimenti accanto.
struct QLabLightRow: View {
    @ObservedObject var model: QLabSyncModel
    let fixture: PatchedFixture
    let sharedAddress: Bool
    @EnvironmentObject var scene: SceneModel          // la posizione rilevata dipende dalle coordinate in scena
    @Environment(\.sectionTheme) private var theme

    private var key: String { fixture.id.uuidString }

    private var header: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(
                get: { model.isSelected(fixture.id) },
                set: { model.setSelected(fixture.id, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .help("Includi questa luce nel pacchetto (uno script per ogni luce spuntata)")
            VStack(alignment: .leading, spacing: 1) {
                Text(fixture.label).font(.callout.weight(.semibold)).lineLimit(1)
                Text("Uni \(fixture.universe) · DMX \(fixture.startAddress)–\(fixture.endAddress)")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            if sharedAddress {
                Image(systemName: "link")
                    .foregroundColor(.orange)
                    .help("Più luci usano lo stesso universo e indirizzo: includi una sola luce come Master.")
            }
            Spacer(minLength: 4)
            positionPill
        }
    }

    private var positionPill: some View {
        let current = model.position(of: fixture)
        return HStack(spacing: 2) {
            ForEach(QLabPosition.allCases) { p in
                Button { model.setPosition(p, of: fixture) } label: {
                    Text(p.rawValue)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundColor(current == p ? Color.white : Color.white.opacity(0.6))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(current == p ? theme.accent.opacity(0.75) : Color.clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(Color.black.opacity(0.25)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
        .help(model.positions[key] == nil ? "Posizione rilevata dalla coordinata X della luce" : "Posizione scelta a mano")
    }

    /// Bozza locale (v4.2): la digitazione non tocca il modello a ogni lettera.
    private var hintField: some View {
        BufferedTextField("Suggerimenti per questa luce…", text: Binding(
            get: { model.hints[key] ?? "" },
            set: { model.hints[key] = $0 }
        ), axis: .vertical, lineLimit: 2...6)
        .textFieldStyle(.glass)
        .help("Cosa deve fare questa luce nel pezzo, es. «Strobo veloce sul ritornello, fascio fisso sul soggetto durante l'assolo»")
    }

    var body: some View {
        // Su pannelli larghi il box dei suggerimenti sta a destra nella stessa riga; altrimenti si apre subito sotto.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 10) {
                header.frame(minWidth: 330)
                hintField.frame(minWidth: 240, maxWidth: .infinity)
            }
            VStack(alignment: .leading, spacing: 6) {
                header
                hintField.padding(.leading, 26)
            }
        }
    }
}

// MARK: - Forma d'onda con zoom, scorrimento e marker

/// Forma d'onda interattiva. Lo zoom e l'inizio della finestra arrivano dal contenitore; la rotellina, lo scorrimento
/// a due dita e il pizzico sono intercettati da `WaveformEventCatcher` (solo mentre il puntatore è sull'onda), così
/// non fanno scorrere la pagina. Il trascinamento dei marker è un gesto proprio del marker: non sposta la vista.
struct WaveformPanel: View {
    @ObservedObject var model: QLabSyncModel
    @ObservedObject var clock: QLabClock
    let duration: Double
    let zoom: Double
    let start: Double
    let accent: Color
    let markerMode: Bool
    let enabled: Bool
    var onSeek: (Double) -> Void
    var onZoom: (_ factor: Double, _ anchor: Double) -> Void
    var onPan: (_ seconds: Double) -> Void

    private struct DragState { var id: UUID; var origin: Double; var time: Double }
    @State private var drag: DragState?
    @State private var renamingID: UUID?

    private var span: Double { duration > 0 ? duration / zoom : 1 }

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let h = max(geo.size.height, 1)
            let sectionStarts = model.markers.filter { $0.kind == .section }.map { $0.time }.sorted()
            ZStack(alignment: .topLeading) {
                // Fondo: onda, testina e gesto di click / scrubbing. I marker stanno sopra, come fratelli, con i loro gesti.
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.35))
                    // Rasterizzata su Metal: il Canvas non osserva l'orologio, cambia solo con traccia, zoom, scorrimento.
                    WaveformCanvas(analysis: model.analysis, duration: duration, sectionStarts: sectionStarts,
                                   start: start, span: span, accent: accent)
                        .drawingGroup()
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    PlayheadView(clock: clock, duration: duration, start: start, span: span, width: w, height: h, accent: accent)

                    if model.analysis == nil {
                        Text(model.isAnalyzing ? "Analisi in corso…" : "Importa una traccia per vedere la forma d'onda")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                .contentShape(Rectangle())
                .gesture(backgroundGesture(width: w))

                if model.analysis != nil { markerLayer(width: w, height: h) }
            }
            .coordinateSpace(name: "wave")
            .background(
                WaveformEventCatcher(
                    enabled: enabled && duration > 0,
                    onScroll: { dx, dy, precise, flags, fraction, width in
                        if !flags.intersection([.command, .option, .control]).isEmpty {
                            // ⌘ / ⌥ + rotella: zoom attorno al puntatore.
                            onZoom(exp(Double(dy) * (precise ? 0.012 : 0.10)), Double(fraction))
                        } else {
                            // Scorrimento orizzontale (anche con la rotella verticale del mouse).
                            let d = abs(dx) > abs(dy) ? dx : dy
                            onPan(-Double(d) * (precise ? 1 : 14) * span / Double(max(width, 1)))
                        }
                    },
                    onMagnify: { magnification, fraction in onZoom(1 + Double(magnification), Double(fraction)) }
                )
            )
        }
    }

    // MARK: Gesto di fondo (testina / nuovo marker)

    private func time(atX x: CGFloat, width: CGFloat) -> Double {
        min(max(start + Double(x / width) * span, 0), duration)
    }

    private func backgroundGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("wave"))
            .onChanged { v in
                guard !markerMode, duration > 0 else { return }
                resignTextFocus()
                onSeek(time(atX: v.location.x, width: width))
            }
            .onEnded { v in
                guard duration > 0 else { return }
                if markerMode {
                    model.addMarker(at: time(atX: v.location.x, width: width))
                } else {
                    model.selectedMarkerID = nil          // click sullo sfondo: nessun marker selezionato
                }
            }
    }

    // MARK: Marker

    @ViewBuilder
    private func markerLayer(width w: CGFloat, height h: CGFloat) -> some View {
        let visible = model.markers.enumerated().filter { _, m in
            if drag?.id == m.id { return true }
            let x = CGFloat((m.time - start) / span) * w
            return x > -80 && x < w + 80
        }
        ForEach(visible, id: \.element.id) { item in
            markerHandle(item.element, lane: item.offset % 3, width: w, height: h)
        }
        if let d = drag {
            // Tempo in tempo reale durante il trascinamento.
            Text("\(QLabTime.format(d.time))  ·  \(QLabTime.seconds(d.time)) s")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(.black)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Capsule().fill(Color.white.opacity(0.95)))
                .fixedSize()
                .offset(x: min(max(CGFloat((d.time - start) / span) * w, 70), w - 70) - 55, y: h - 28)
                .allowsHitTesting(false)
        }
    }

    private func markerHandle(_ m: QLabMarker, lane: Int, width w: CGFloat, height h: CGFloat) -> some View {
        let isSelected = model.selectedMarkerID == m.id
        let t = (drag?.id == m.id) ? (drag?.time ?? m.time) : m.time
        let x = CGFloat((t - start) / span) * w
        let color = QLabPalette.color(for: m.kind)
        return ZStack {
            Rectangle()
                .fill(color.opacity(isSelected ? 1 : 0.85))
                .frame(width: isSelected ? 3 : 1.5, height: h)
                .shadow(color: color.opacity(isSelected ? 0.9 : 0), radius: 4)
        }
        .frame(width: 14, height: h)
        .contentShape(Rectangle())
        .overlay(alignment: .topLeading) {
            Text(m.label.isEmpty ? "—" : m.label)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.black)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 5).padding(.vertical, 1.5)
                .background(Capsule().fill(color.opacity(isSelected ? 1 : 0.85)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(isSelected ? 0.95 : 0), lineWidth: 1))
                .offset(x: 9, y: 20 + CGFloat(lane) * 15)
        }
        .offset(x: x - 7, y: 0)
        .onTapGesture(count: 2) {
            resignTextFocus()
            model.selectedMarkerID = m.id
            renamingID = m.id
        }
        .onTapGesture {
            resignTextFocus()
            model.selectedMarkerID = m.id
        }
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .named("wave"))
                .onChanged { v in
                    if drag?.id != m.id {
                        resignTextFocus()
                        drag = DragState(id: m.id, origin: m.time, time: m.time)
                        model.selectedMarkerID = m.id
                    }
                    guard let origin = drag?.origin else { return }
                    let dt = Double(v.translation.width / w) * span
                    drag?.time = min(max(origin + dt, 0), duration)
                }
                .onEnded { _ in
                    if let d = drag, d.id == m.id { model.setMarkerTime(m.id, d.time) }
                    drag = nil
                }
        )
        .popover(isPresented: Binding(
            get: { renamingID == m.id },
            set: { if !$0 { renamingID = nil } }
        ), arrowEdge: .bottom) {
            markerEditor(m)
        }
        .help("\(m.kind.title): trascina per spostare, doppio click per modificare, ⌫ per eliminare")
    }

    private func markerEditor(_ m: QLabMarker) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(QLabPalette.color(for: m.kind)).frame(width: 9, height: 9)
                Text(m.kind.title).font(.caption.bold())
            }
            BufferedTextField("Etichetta", text: Binding(
                get: { m.label },
                set: { model.setMarkerLabel(m.id, $0) }
            ))
            .textFieldStyle(.roundedBorder)
            BufferedTextField("MM:SS.cc", text: Binding(
                get: { QLabTime.format(model.markers.first(where: { $0.id == m.id })?.time ?? m.time) },
                set: { if let t = QLabTime.parse($0) { model.setMarkerTime(m.id, t) } }
            ), debounce: nil)
            .textFieldStyle(.roundedBorder)
            .font(.system(.body, design: .monospaced))
            HStack {
                Button("Elimina", role: .destructive) { renamingID = nil; model.removeMarker(m.id) }
                Spacer()
                Button("Fine") { renamingID = nil }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .frame(width: 260)
    }
}

/// Navigatore: la traccia intera in miniatura con il rettangolo della parte visibile, trascinabile.
struct WaveformNavigator: View {
    let duration: Double
    let markers: [QLabMarker]
    let start: Double
    let span: Double
    var onMove: (Double) -> Void

    @State private var grab: CGFloat?

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let d = max(duration, 0.001)
            let vw = min(max(CGFloat(span / d) * w, 8), w)
            let x0 = min(max(CGFloat(start / d) * w, 0), w - vw)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                ForEach(markers) { m in
                    Rectangle()
                        .fill(QLabPalette.color(for: m.kind).opacity(0.85))
                        .frame(width: 1, height: 8)
                        .offset(x: CGFloat(m.time / d) * w)
                }
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.white.opacity(0.16))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.white.opacity(0.55), lineWidth: 1))
                    .frame(width: vw)
                    .offset(x: x0)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard duration > 0 else { return }
                        if grab == nil {
                            let inside = v.startLocation.x >= x0 && v.startLocation.x <= x0 + vw
                            grab = inside ? v.startLocation.x - x0 : vw / 2
                        }
                        onMove(Double((v.location.x - (grab ?? 0)) / w) * d)
                    }
                    .onEnded { _ in grab = nil }
            )
        }
        .frame(maxWidth: .infinity)
        .frame(height: 14)
        .clipped()
        .help("Parte visibile della traccia: trascina per scorrere")
    }
}

// MARK: - Rotellina e pizzico sull'onda

/// Intercetta rotellina / trackpad e pizzico solo quando il puntatore è sopra l'onda. Il view è trasparente al mouse
/// (`hitTest` nil): click e trascinamenti arrivano ai gesti SwiftUI.
struct WaveformEventCatcher: NSViewRepresentable {
    var enabled: Bool
    var onScroll: (_ dx: CGFloat, _ dy: CGFloat, _ precise: Bool, _ flags: NSEvent.ModifierFlags,
                   _ xFraction: CGFloat, _ width: CGFloat) -> Void
    var onMagnify: (_ magnification: CGFloat, _ xFraction: CGFloat) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.owner = self
        return v
    }

    func updateNSView(_ nsView: CatcherView, context: Context) { nsView.owner = self }

    final class CatcherView: NSView {
        var owner: WaveformEventCatcher?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
                self?.handle(event) ?? event
            }
        }

        private func removeMonitor() {
            if let m = monitor { NSEvent.removeMonitor(m) }
            monitor = nil
        }

        deinit { removeMonitor() }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let owner, owner.enabled, let window, event.window === window, !isHiddenOrHasHiddenAncestor,
                  bounds.width > 1 else { return event }
            let p = convert(event.locationInWindow, from: nil)
            guard bounds.contains(p) else { return event }
            let fraction = min(max(p.x / bounds.width, 0), 1)
            switch event.type {
            case .scrollWheel:
                owner.onScroll(event.scrollingDeltaX, event.scrollingDeltaY, event.hasPreciseScrollingDeltas,
                               event.modifierFlags, fraction, bounds.width)
                return nil
            case .magnify:
                owner.onMagnify(event.magnification, fraction)
                return nil
            default:
                return event
            }
        }
    }
}

// MARK: - Disegno

/// Disegna righello, sezioni, beat e inviluppo della sola parte visibile. I marker sono viste a parte (cliccabili e
/// trascinabili). Non osserva l'orologio: non si ridisegna durante la riproduzione.
struct WaveformCanvas: View {
    let analysis: AudioAnalysis?
    let duration: Double
    let sectionStarts: [Double]
    let start: Double
    let span: Double
    let accent: Color

    private static let rulerSteps: [Double] = [0.01, 0.02, 0.05, 0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800]

    var body: some View {
        Canvas { ctx, size in
            guard duration > 0, span > 0 else { return }
            let w = size.width, h = size.height
            let rulerH: CGFloat = 16
            let bodyH = h - rulerH
            let mid = rulerH + bodyH / 2
            func xOf(_ t: Double) -> CGFloat { CGFloat((t - start) / span) * w }

            // Bande delle sezioni (derivate dai marker di sezione, quindi seguono le modifiche dell'utente).
            for (i, s0) in sectionStarts.enumerated() where i % 2 == 0 {
                let s1 = i + 1 < sectionStarts.count ? sectionStarts[i + 1] : duration
                let x0 = max(xOf(s0), 0), x1 = min(xOf(s1), w)
                if x1 > x0 {
                    ctx.fill(Path(CGRect(x: x0, y: rulerH, width: x1 - x0, height: bodyH)), with: .color(accent.opacity(0.07)))
                }
            }

            // Righello dei tempi.
            let step = Self.rulerSteps.first { CGFloat($0 / span) * w >= 90 } ?? 1800
            var k = Int(ceil(start / step))
            var ticks = Path()
            var grid = Path()
            while Double(k) * step <= start + span {
                let t = Double(k) * step
                let x = xOf(t)
                ticks.move(to: CGPoint(x: x, y: 0)); ticks.addLine(to: CGPoint(x: x, y: rulerH))
                grid.move(to: CGPoint(x: x, y: rulerH)); grid.addLine(to: CGPoint(x: x, y: h))
                let label = step < 1 ? QLabTime.format(t) : String(format: "%d:%02d", Int(t) / 60, Int(t) % 60)
                ctx.draw(Text(label).font(.system(size: 9, design: .monospaced)).foregroundColor(Color.white.opacity(0.6)),
                         at: CGPoint(x: x + 3, y: rulerH / 2), anchor: .leading)
                k += 1
            }
            ctx.stroke(grid, with: .color(.white.opacity(0.05)), lineWidth: 0.5)
            ctx.stroke(ticks, with: .color(.white.opacity(0.35)), lineWidth: 0.75)

            guard let a = analysis, a.hop > 0, !a.envelope.isEmpty else { return }

            // Beat (solo se abbastanza distanziati).
            if let bpm = a.bpm, a.beats.count > 1, CGFloat(60 / bpm / span) * w >= 4 {
                var p = Path()
                for b in a.beats where b >= start - 1 && b <= start + span + 1 {
                    let x = xOf(b)
                    p.move(to: CGPoint(x: x, y: h - 6))
                    p.addLine(to: CGPoint(x: x, y: h))
                }
                ctx.stroke(p, with: .color(.white.opacity(0.35)), lineWidth: 0.75)
            }

            // Forma d'onda.
            let env = a.envelope
            let amp = bodyH / 2 - 6
            let gradient = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [accent, accent.opacity(0.55)]),
                startPoint: CGPoint(x: 0, y: rulerH), endPoint: CGPoint(x: 0, y: h))
            let samplesPerPixel = span / a.hop / Double(w)
            if samplesPerPixel >= 1 {
                // Massimo dell'inviluppo per colonna di pixel.
                var path = Path()
                let columns = max(Int(w), 1)
                for c in 0..<columns {
                    let t0 = start + Double(c) / Double(w) * span
                    let t1 = start + Double(c + 1) / Double(w) * span
                    let lo = max(Int(t0 / a.hop), 0)
                    if lo >= env.count { break }
                    let hi = min(max(Int(t1 / a.hop), lo + 1), env.count)
                    var m: Float = 0
                    var i = lo
                    while i < hi { m = max(m, env[i]); i += 1 }
                    let half = CGFloat(m) * amp
                    path.move(to: CGPoint(x: CGFloat(c) + 0.5, y: mid - half))
                    path.addLine(to: CGPoint(x: CGFloat(c) + 0.5, y: mid + half))
                }
                ctx.stroke(path, with: gradient, lineWidth: 1)
            } else {
                // Zoom spinto: poche misure per pixel, profilo continuo che le collega.
                let i0 = max(Int(floor(start / a.hop)) - 1, 0)
                let i1 = min(Int(ceil((start + span) / a.hop)) + 1, env.count - 1)
                if i1 > i0 {
                    var path = Path()
                    path.move(to: CGPoint(x: xOf(Double(i0) * a.hop), y: mid - CGFloat(env[i0]) * amp))
                    for i in (i0 + 1)...i1 {
                        path.addLine(to: CGPoint(x: xOf(Double(i) * a.hop), y: mid - CGFloat(env[i]) * amp))
                    }
                    for i in stride(from: i1, through: i0, by: -1) {
                        path.addLine(to: CGPoint(x: xOf(Double(i) * a.hop), y: mid + CGFloat(env[i]) * amp))
                    }
                    path.closeSubpath()
                    ctx.fill(path, with: gradient)
                }
            }
        }
    }
}

struct PlayheadView: View {
    @ObservedObject var clock: QLabClock
    let duration: Double
    let start: Double
    let span: Double
    let width: CGFloat
    let height: CGFloat
    let accent: Color

    var body: some View {
        let x = duration > 0 && span > 0 ? CGFloat((clock.time - start) / span) * width : -10
        Rectangle()
            .fill(Color.white)
            .frame(width: 2, height: height)
            .shadow(color: accent.opacity(0.9), radius: 4)
            .offset(x: x - 1)
            .opacity(x >= -1 && x <= width + 1 ? 1 : 0)
            .allowsHitTesting(false)
    }
}
