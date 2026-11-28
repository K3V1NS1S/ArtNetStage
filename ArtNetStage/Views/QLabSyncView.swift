import SwiftUI
import AppKit

/// Scheda «QLab» (v4.0): A) audio e analisi, B) luci con posizione e suggerimenti, C) pacchetto per NotebookLM,
/// D) script generati, simulazione 3D ed esportazione.
struct QLabSyncView: View {
    @ObservedObject var model: QLabSyncModel
    @EnvironmentObject var patch: PatchManager
    @EnvironmentObject var scene: SceneModel
    @Environment(\.sectionTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                audioBox
                fixturesBox
                ForEach(Array(model.selectedFixtures.enumerated()), id: \.element.id) { i, f in
                    QLabFixtureCard(model: model, fixture: f, number: i + 1, total: model.selectedFixtures.count)
                }
                packageBox
                simulationBox
                if let message = model.statusMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
            }
            .padding(12)
        }
    }

    // MARK: A — Audio

    @State private var markerMode = false

    private var audioBox: some View {
        GroupBox(label: Label("A · Traccia audio e analisi", systemImage: "waveform")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button { model.importAudio() } label: { Label("Importa traccia…", systemImage: "square.and.arrow.down") }
                    if model.isAnalyzing {
                        ProgressView().controlSize(.small)
                        Text("Analisi in corso…").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                if let url = model.audioURL {
                    Text(url.lastPathComponent)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("Formati: WAV, MP3, AIFF, M4A. L'analisi avviene tutta in locale.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                transport

                WaveformView(
                    analysis: model.analysis,
                    duration: model.duration,
                    markers: model.markers,
                    clock: model.clock,
                    accent: theme.accent,
                    markerMode: markerMode,
                    onSeek: { model.seek(to: $0) },
                    onAddMarker: { model.addMarker(at: $0) }
                )
                .frame(height: 112)

                HStack(spacing: 10) {
                    Toggle(isOn: $markerMode) { Text("Click sulla forma d'onda = nuovo marker").font(.caption) }
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    Spacer()
                }
                Text(markerMode
                     ? "Modalità marker: ogni click aggiunge un marker al punto cliccato."
                     : "Click o trascinamento sulla forma d'onda: sposta la testina (scrubbing).")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if let a = model.analysis { analysisSummary(a) }
                markersList
            }
            .padding(6)
        }
    }

    private var transport: some View {
        HStack(spacing: 8) {
            Button { model.togglePlay() } label: {
                Image(systemName: model.transport == .playing ? "pause.fill" : "play.fill")
            }
            .disabled(!model.canPlay)
            .help(model.transport == .playing ? "Pausa" : "Play: riproduce la traccia ed esegue gli script nel 3D")
            Button { model.stop() } label: { Image(systemName: "stop.fill") }
                .disabled(model.transport == .stopped)
                .help("Stop: testina a 00:00.00 e ripristino dell'ingresso Art-Net")
            Button { model.addMarker(at: model.clock.time) } label: { Label("Marker qui", systemImage: "mappin.and.ellipse") }
                .disabled(!model.canPlay)
                .help("Aggiunge un marker alla posizione della testina (anche durante l'ascolto)")
            Spacer()
            ClockLabel(clock: model.clock, duration: model.duration)
        }
        .controlSize(.regular)
    }

    private func analysisSummary(_ a: AudioAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                stat("Durata", QLabTime.format(a.duration))
                stat("BPM stimato", a.bpm.map { String(format: "%.1f", $0) } ?? "—")
                stat("Beat", "\(a.beats.count)")
                stat("Picchi", "\(a.peaks.count)")
            }
            DisclosureGroup("Cambi di sezione (\(a.sections.count))") {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(a.sections, id: \.self) { s in
                        eventRow(time: s.start, text: s.label, detail: String(format: "energia %.2f", s.level))
                    }
                }
            }
            DisclosureGroup("Picchi energetici (\(a.peaks.count))") {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(a.peaks, id: \.self) { p in
                        eventRow(time: p.time, text: "Picco", detail: String(format: "energia %.2f", p.energy))
                    }
                }
            }
            Text("L'analisi è un'euristica: usa i marker per correggere o aggiungere i punti importanti.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .font(.callout)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.system(.callout, design: .monospaced).weight(.semibold))
        }
    }

    private func eventRow(time: Double, text: String, detail: String) -> some View {
        HStack(spacing: 8) {
            Button { model.seek(to: time) } label: {
                Text("\(QLabTime.format(time))  (\(QLabTime.seconds(time)) s)")
                    .font(.system(.caption, design: .monospaced))
            }
            .buttonStyle(.plain)
            .help("Vai a questo punto")
            Text(text).font(.caption)
            Text(detail).font(.caption2).foregroundStyle(.secondary)
            Spacer()
            Button { model.addMarker(at: time, label: text) } label: { Image(systemName: "plus.circle") }
                .buttonStyle(.plain)
                .help("Crea un marker qui")
        }
    }

    private var markersList: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Marker manuali (\(model.markers.count))").font(.caption.bold())
                Spacer()
            }
            if model.markers.isEmpty {
                Text("Nessun marker. Aggiungine durante l'ascolto o cliccando sulla forma d'onda.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            ForEach(model.markers) { m in
                QLabMarkerRow(model: model, marker: m)
            }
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
                        .foregroundStyle(.secondary)
                } else {
                    Text("Spunta le luci da includere. La posizione (Sinistra / Centro / Destra) è rilevata dalla coordinata X rispetto al soggetto (manichino o Kevin, altrimenti il centro del palco) e si cambia con la pillola. Con più proiettori sullo stesso indirizzo DMX scegli una sola luce «Master».")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
        GroupBox(label: Label("C · Pacchetto per NotebookLM", systemImage: "doc.on.clipboard")) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Durata, BPM, marker, picchi e sezioni; per ciascuna delle \(model.selected.count) luci coinvolte nome, posizione, Parametri QLab, intervalli DMX e suggerimenti; istruzioni per ottenere \(model.selected.count) script AppleScript separati e numerati.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button { model.copyPackage() } label: {
                        Label("Copia Pacchetto per NotebookLM", systemImage: "doc.on.clipboard.fill")
                            .font(.callout.weight(.semibold))
                    }
                    .disabled(model.selected.isEmpty)
                    Spacer()
                }
                if model.selected.isEmpty {
                    Text("Includi almeno una luce nella sezione B.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            .padding(6)
        }
    }

    // MARK: D — Simulazione

    private var simulationBox: some View {
        GroupBox(label: Label("D · Anteprima 3D degli script", systemImage: "play.rectangle.fill")) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Esegui gli script nella vista 3D durante Play", isOn: $model.simulationEnabled)
                    .toggleStyle(.switch)
                HStack(spacing: 8) {
                    Button { model.togglePlay() } label: {
                        Label(model.transport == .playing ? "Pausa" : "Play", systemImage: model.transport == .playing ? "pause.fill" : "play.fill")
                    }
                    .disabled(!model.canPlay)
                    Button { model.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                        .disabled(model.transport == .stopped)
                    Spacer()
                    ClockLabel(clock: model.clock, duration: model.duration)
                }
                if model.transport != .stopped && model.simulationEnabled && !model.scriptInfo.isEmpty {
                    Label("Simulazione attiva: le luci con uno script ignorano l'ingresso Art-Net finché non premi Stop.", systemImage: "bolt.fill")
                        .font(.caption)
                        .foregroundStyle(theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Incolla uno script nel box di ciascuna luce (sopra) e premi Play: le luci con script si muovono, cambiano colore e lampeggiano nel 3D. Allo Stop torna l'ingresso Art-Net.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Comandi riconosciuti: set light \"Parametro\" to valore [in N seconds], delay N, at MM:SS.cc, set pre wait of … to N, anche dentro «set command text of … to \"…\"». Valori: 0–255, 50%, 90deg, 8hz, 30rpm, nomi (\"Rosso\"), open/off/static/on.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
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

struct QLabMarkerRow: View {
    @ObservedObject var model: QLabSyncModel
    let marker: QLabMarker
    @State private var timeText = ""

    var body: some View {
        HStack(spacing: 6) {
            Button { model.seek(to: marker.time) } label: { Image(systemName: "arrow.right.to.line") }
                .buttonStyle(.plain)
                .help("Vai al marker")
            TextField("MM:SS.cc", text: $timeText)
                .textFieldStyle(.glass)
                .font(.system(.caption, design: .monospaced))
                .frame(width: 84)
                .onSubmit(commit)
            TextField("Etichetta (es. Assolo, Ritornello 1)", text: Binding(
                get: { marker.label },
                set: { v in
                    if let i = model.markers.firstIndex(where: { $0.id == marker.id }) { model.markers[i].label = v }
                }
            ))
            .textFieldStyle(.glass)
            Text("\(QLabTime.seconds(marker.time)) s")
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .trailing)
            Button { model.removeMarker(marker.id) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(Color.red.opacity(0.7)) }
                .buttonStyle(.plain)
                .help("Elimina marker")
        }
        .onAppear { timeText = QLabTime.format(marker.time) }
        .onChange(of: marker.time) { timeText = QLabTime.format($0) }
    }

    private func commit() {
        if let t = QLabTime.parse(timeText) { model.setMarkerTime(marker.id, t) }
        timeText = QLabTime.format(marker.time)
    }
}

// MARK: - Card di una fixture selezionata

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
            .help("Includi questa luce nel pacchetto")
            VStack(alignment: .leading, spacing: 1) {
                Text(fixture.label).font(.callout.weight(.semibold)).lineLimit(1)
                Text("Uni \(fixture.universe) · DMX \(fixture.startAddress)–\(fixture.endAddress)")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if sharedAddress {
                Image(systemName: "link")
                    .foregroundStyle(.orange)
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
                        .foregroundStyle(current == p ? Color.white : Color.white.opacity(0.6))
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

    private var hintField: some View {
        TextField("Suggerimenti per questa luce…", text: Binding(
            get: { model.hints[key] ?? "" },
            set: { model.hints[key] = $0 }
        ), axis: .vertical)
        .lineLimit(1...4)
        .textFieldStyle(.glass)
        .help("Cosa deve fare questa luce nel pezzo, es. «Strobo veloce sul ritornello, fascio fisso sul soggetto durante l'assolo»")
    }

    var body: some View {
        // Su pannelli larghi il box dei suggerimenti sta a destra nella stessa riga; altrimenti si apre subito sotto.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 10) {
                header.frame(minWidth: 330)
                hintField.frame(minWidth: 200)
            }
            VStack(alignment: .leading, spacing: 6) {
                header
                hintField.padding(.leading, 26)
            }
        }
    }
}

/// Box di ritorno di una luce coinvolta (sezione D): intestato con nome e posizione, contiene lo script.
struct QLabFixtureCard: View {
    @ObservedObject var model: QLabSyncModel
    let fixture: PatchedFixture
    let number: Int
    let total: Int
    @EnvironmentObject var scene: SceneModel
    @Environment(\.sectionTheme) private var theme

    private var key: String { fixture.id.uuidString }
    private var mapped: [(Int, ChannelDefinition)] {
        fixture.profile.channels.enumerated().compactMap { i, c in (c.qlabParam ?? "").isEmpty ? nil : (i, c) }
    }

    private func editor(_ text: Binding<String>, height: CGFloat, mono: Bool) -> some View {
        TextEditor(text: text)
            .font(mono ? .system(.caption, design: .monospaced) : .callout)
            .frame(height: height)
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.28)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
    }

    var body: some View {
        GroupBox(label: HStack(spacing: 6) {
            Label("Script \(number) di \(total) · \(fixture.label)", systemImage: "lightbulb.fill")
            Text(model.position(of: fixture).rawValue)
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Capsule().fill(theme.accent.opacity(0.30)))
        }) {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(fixture.profile.modelName) · Uni \(fixture.universe) · DMX \(fixture.startAddress)–\(fixture.endAddress)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)

                // Parametri QLab
                if mapped.isEmpty {
                    Label("Nessun Parametro QLab mappato: impostali nella scheda Luci, accanto a ogni canale.", systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    DisclosureGroup("Parametri QLab (\(mapped.count))") {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(mapped, id: \.0) { i, c in
                                HStack(spacing: 6) {
                                    Text("CH \(i + 1)").font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
                                    Text(c.qlabParam ?? "").font(.system(.caption, design: .monospaced).weight(.semibold))
                                    Text(c.role.label).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .font(.caption)
                }
                if let hint = model.hints[key], !hint.isEmpty {
                    Text("Suggerimenti: \(hint)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("Script QLab restituito da NotebookLM").font(.caption.bold())
                editor(Binding(get: { model.scripts[key] ?? "" }, set: { model.scripts[key] = $0 }), height: 150, mono: true)
                scriptInfo
                HStack {
                    Button { model.copyScript(for: fixture.id) } label: { Label("Copia", systemImage: "doc.on.doc") }
                    Button { model.exportScript(for: fixture) } label: { Label("Esporta...", systemImage: "square.and.arrow.up") }
                    Spacer()
                    Button { model.scripts[key] = "" } label: { Image(systemName: "trash") }
                        .help("Svuota lo script")
                }
                .controlSize(.small)
            }
            .padding(6)
        }
    }

    @ViewBuilder
    private var scriptInfo: some View {
        if let info = model.scriptInfo[fixture.id] {
            VStack(alignment: .leading, spacing: 2) {
                Label("\(info.events) comandi riconosciuti · durata \(QLabTime.format(info.duration))",
                      systemImage: info.events > 0 ? "checkmark.seal" : "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(info.events > 0 ? theme.accent : Color.orange)
                ForEach(Array(info.warnings.prefix(4)), id: \.self) { w in
                    Text("• \(w)").font(.caption2).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if info.warnings.count > 4 {
                    Text("… e altri \(info.warnings.count - 4) avvisi").font(.caption2).foregroundStyle(.secondary)
                }
            }
        } else {
            Text("Incolla qui lo script ricevuto da NotebookLM.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Forma d'onda

struct WaveformView: View {
    let analysis: AudioAnalysis?
    let duration: Double
    let markers: [QLabMarker]
    @ObservedObject var clock: QLabClock
    let accent: Color
    let markerMode: Bool
    var onSeek: (Double) -> Void
    var onAddMarker: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.35))
                WaveformCanvas(analysis: analysis, duration: duration, markers: markers, accent: accent)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                PlayheadView(clock: clock, duration: duration, width: width, height: geo.size.height, accent: accent)
                if analysis == nil {
                    Text("Importa una traccia per vedere la forma d'onda")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard !markerMode, duration > 0 else { return }
                        onSeek(Double(min(max(v.location.x / width, 0), 1)) * duration)
                    }
                    .onEnded { v in
                        guard markerMode, duration > 0 else { return }
                        onAddMarker(Double(min(max(v.location.x / width, 0), 1)) * duration)
                    }
            )
        }
    }
}

/// Disegna inviluppo, sezioni, beat e marker. Non osserva l'orologio: non si ridisegna durante la riproduzione.
struct WaveformCanvas: View {
    let analysis: AudioAnalysis?
    let duration: Double
    let markers: [QLabMarker]
    let accent: Color

    var body: some View {
        Canvas { ctx, size in
            guard duration > 0 else { return }
            let w = size.width, h = size.height
            let mid = h / 2

            if let a = analysis {
                // Sezioni: bande alternate con etichetta.
                for (i, s) in a.sections.enumerated() {
                    let x0 = CGFloat(s.start / duration) * w
                    let x1 = CGFloat((i + 1 < a.sections.count ? a.sections[i + 1].start : duration) / duration) * w
                    if i % 2 == 0 {
                        ctx.fill(Path(CGRect(x: x0, y: 0, width: max(x1 - x0, 0), height: h)), with: .color(accent.opacity(0.07)))
                    }
                    ctx.draw(Text(s.label).font(.system(size: 8, weight: .semibold)).foregroundStyle(Color.white.opacity(0.55)),
                             at: CGPoint(x: x0 + 3, y: 7), anchor: .leading)
                }
                // Beat (solo se abbastanza distanziati).
                if a.beats.count > 1, w / CGFloat(a.beats.count) >= 4 {
                    var p = Path()
                    for b in a.beats {
                        let x = CGFloat(b / duration) * w
                        p.move(to: CGPoint(x: x, y: h - 6))
                        p.addLine(to: CGPoint(x: x, y: h))
                    }
                    ctx.stroke(p, with: .color(.white.opacity(0.35)), lineWidth: 0.75)
                }
                // Forma d'onda: massimo dell'inviluppo per colonna di pixel.
                let env = a.envelope
                let columns = max(Int(w), 1)
                var path = Path()
                for c in 0..<columns {
                    let lo = c * env.count / columns
                    let hi = max(min((c + 1) * env.count / columns, env.count), lo + 1)
                    var m: Float = 0
                    var i = lo
                    while i < hi && i < env.count { m = max(m, env[i]); i += 1 }
                    let amp = CGFloat(m) * (mid - 12)
                    path.move(to: CGPoint(x: CGFloat(c) + 0.5, y: mid - amp))
                    path.addLine(to: CGPoint(x: CGFloat(c) + 0.5, y: mid + amp))
                }
                ctx.stroke(path, with: .linearGradient(
                    Gradient(colors: [accent, accent.opacity(0.55)]),
                    startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: h)), lineWidth: 1)
                // Picchi energetici.
                for p in a.peaks {
                    let x = CGFloat(p.time / duration) * w
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 2, y: h - 12, width: 4, height: 4)), with: .color(.white.opacity(0.8)))
                }
            }
            // Marker manuali.
            for m in markers {
                let x = CGFloat(m.time / duration) * w
                var line = Path()
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: h))
                ctx.stroke(line, with: .color(Color.yellow.opacity(0.9)), lineWidth: 1)
                ctx.draw(Text(m.label).font(.system(size: 8, weight: .bold)).foregroundStyle(Color.yellow),
                         at: CGPoint(x: x + 3, y: h - 20), anchor: .leading)
            }
        }
    }
}

struct PlayheadView: View {
    @ObservedObject var clock: QLabClock
    let duration: Double
    let width: CGFloat
    let height: CGFloat
    let accent: Color

    var body: some View {
        let x = duration > 0 ? CGFloat(min(max(clock.time / duration, 0), 1)) * width : 0
        Rectangle()
            .fill(Color.white)
            .frame(width: 2, height: height)
            .shadow(color: accent.opacity(0.9), radius: 4)
            .offset(x: x - 1)
            .allowsHitTesting(false)
    }
}
