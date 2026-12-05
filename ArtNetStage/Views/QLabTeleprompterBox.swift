import SwiftUI
import AppKit

/// «Testo / Teleprompter» (v4.9, esteso nella 4.12).
///
/// Con le REGIONI create nella scheda Testo c'è un box di testo per ciascuna regione (con la sua etichetta, es.
/// Strofa 1 o Ritornello): è il blocco che il Teleprompter mostra mentre la regione è attiva. Senza regioni restano i
/// box per marker luci della 4.9, esattamente come prima. Box vuoto = parte strumentale: schermo nero.
///
/// Modalità: «Cambio pagina netto» (una pagina per regione, sostituita nettamente dalla successiva) oppure «Testo unico
/// scorrevole» (tutto il testo in un'unica sequenza che avanza con regioni e marker delle frasi). `Anticipo` (0–5 s,
/// passo 0,5) fa comparire ogni Text Cue prima del suo istante: pre wait = max(0, tempo − anticipo).
struct QLabTeleprompterBox: View {
    @ObservedObject var model: QLabSyncModel
    @AppStorage("qlabTeleprompterOpen") private var expanded = true
    @AppStorage("qlabTeleprompterLegacyOpen") private var legacyExpanded = false

    private var sortedMarkers: [QLabMarker] { model.markers.sorted { $0.time < $1.time } }
    private var sortedRegions: [QLabRegion] { model.regions.sorted { $0.start < $1.start } }

    var body: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(introText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    optionsRow
                    modeRow
                    sourceSection

                    HStack(spacing: 10) {
                        Button { model.copyTextCueScript() } label: {
                            Label("Copia Script Text Cue QLab 5", systemImage: "text.badge.checkmark")
                                .font(.callout.weight(.semibold))
                        }
                        .buttonStyle(GlassButtonStyle(prominent: true))
                        .disabled(!hasSource)
                        Text(summary)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Spacer(minLength: 0)
                    }
                    Text(footnote)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 8)
            } label: {
                Label("Testo / Teleprompter", systemImage: "text.alignleft")
                    .font(.headline)
            }
            .padding(6)
        }
    }

    // MARK: Testi

    private var hasSource: Bool { model.teleprompterUsesRegions || !sortedMarkers.isEmpty }

    private var introText: String {
        if model.teleprompterUsesRegions {
            return "Scrivi sotto ogni regione il testo (e/o gli accordi) di quella parte del brano: l'etichetta è la stessa della regione sulla forma d'onda. Lascia vuoto il box nelle parti strumentali (Intro, Assolo, Finale): lì lo schermo resta nero. I marker di testo dentro una regione corrispondono, in ordine, alle righe del suo blocco."
        }
        return "Incolla sotto ogni marker il testo (e/o gli accordi) di quella sezione. Lascia vuoto il box nelle parti strumentali (Intro, Assolo, Finale): lì il testo precedente si ferma e lo schermo resta nero fino al marker successivo con testo. Per lavorare per regioni (Strofa, Ritornello…) trascina sulla forma d'onda (scheda Testo, in alto) per creare le regioni."
    }

    private var summary: String {
        let st = model.teleprompterStats
        return "\(st.withText) con testo · \(st.blank) strumentali · \(st.pages) Text Cue"
    }

    private var footnote: String {
        switch model.teleprompterMode {
        case .pagina:
            return "Lo script crea in QLab 5 un Group Cue in modalità Timeline: un Text Cue per ogni pagina (pre wait = tempo − anticipo) e uno Stop Cue che la ferma a fine sezione o nel momento in cui compare la successiva, così i testi non si sovrappongono. Incollalo in Script Editor ed eseguilo con il workspace aperto."
        case .scorrevole:
            let rows = QLabSyncModel.scrollWindowLines
            return "Lo script crea in QLab 5 un Group Cue in modalità Timeline con il testo unico: a ogni regione e a ogni frase compare un Text Cue con la sequenza avanzata (\(rows) righe alla volta) e lo Stop Cue ferma il precedente. Lo scorrimento avviene quindi a scatti sincronizzati con le frasi. Incollalo in Script Editor ed eseguilo con il workspace aperto."
        }
    }

    // MARK: Opzioni

    private var optionsRow: some View {
        HStack(spacing: 12) {
            Text("Video Stage")
                .font(.caption)
            BufferedTextField("Vuoto = stage predefinito (es. Teleprompter)", text: $model.teleprompterStage)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 300)
            Text("Font")
                .font(.caption)
            Stepper(value: $model.teleprompterFontSize, in: 16...300, step: 4) {
                Text("\(Int(model.teleprompterFontSize)) pt")
                    .font(.system(.caption, design: .monospaced))
                    .frame(width: 52, alignment: .trailing)
            }
            .fixedSize()
            Spacer(minLength: 0)
        }
    }

    private var modePicker: some View {
        HStack(spacing: 8) {
            Text("Modalità").font(.caption)
            Picker("", selection: $model.teleprompterMode) {
                ForEach(QLabTeleprompterMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 400)
        }
    }

    private var leadStepper: some View {
        Stepper(value: $model.teleprompterLead, in: 0...5, step: 0.5) {
            Text(String(format: "Anticipo: %.1f s", model.teleprompterLead))
                .font(.system(.caption, design: .monospaced))
        }
        .fixedSize()
        .help("Ogni Text Cue compare prima del suo istante: pre wait = max(0, tempo − anticipo)")
    }

    private var modeRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                modePicker
                leadStepper
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 6) {
                modePicker
                leadStepper
            }
        }
    }

    // MARK: Sorgente del testo

    @ViewBuilder
    private var sourceSection: some View {
        if model.teleprompterUsesRegions {
            ForEach(sortedRegions) { region in
                RegionTextBox(model: model, region: region)
            }
            if !sortedMarkers.isEmpty {
                DisclosureGroup(isExpanded: $legacyExpanded) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(sortedMarkers) { marker in
                            MarkerTextBox(model: model, marker: marker)
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text("Testo per marker luci (4.9): ignorato finché esistono regioni")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        } else if sortedMarkers.isEmpty {
            Text("Nessuna regione e nessun marker: crea regioni trascinando sulla forma d'onda, oppure usa i marker luci della scheda Luci (box per marker, come nella 4.9).")
                .font(.caption)
                .foregroundColor(.orange)
        } else {
            ForEach(sortedMarkers) { marker in
                MarkerTextBox(model: model, marker: marker)
            }
        }
    }
}

/// Box di una regione: intestazione `[inizio → fine]` con l'etichetta modificabile e campo di testo multilinea.
private struct RegionTextBox: View {
    @ObservedObject var model: QLabSyncModel
    let region: QLabRegion

    private var color: Color { QLabRegionPalette.color(region.colorIndex) }
    private var markerCount: Int { model.textMarkers(in: region).count }
    private var lineCount: Int { QLabSyncModel.textLines(region.text).count }
    private var mismatch: Bool { markerCount > 0 && markerCount != lineCount }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text("[\(QLabTime.format(region.start)) → \(QLabTime.format(region.end))]")
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .lineLimit(1)
                BufferedTextField("Etichetta (es. Strofa 1, Ritornello)", text: Binding(
                    get: { model.region(region.id)?.label ?? region.label },
                    set: { model.setRegionLabel(region.id, $0) }
                ))
                .textFieldStyle(.glass)
                .frame(maxWidth: 260)
                Spacer(minLength: 0)
                infoText
            }
            BufferedTextEditor(text: Binding(
                get: { model.regionText(region.id) },
                set: { model.setRegionText($0, for: region.id) }
            ))
            .font(.system(.body, design: .monospaced))
            .scrollContentBackground(.hidden)
            .frame(minHeight: 64, maxHeight: 150)
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(color.opacity(0.45)))
        }
    }

    @ViewBuilder
    private var infoText: some View {
        if lineCount == 0 {
            Text("strumentale · schermo nero")
                .font(.caption2)
                .foregroundColor(.secondary)
        } else {
            Text("\(lineCount) righe · \(markerCount) marker di testo")
                .font(.caption2)
                .foregroundColor(mismatch ? Color.orange : Color.secondary)
                .help(mismatch
                      ? "I marker di testo e le righe del blocco non coincidono: l'N-esimo marker corrisponde alla N-esima riga."
                      : "L'N-esimo marker di testo della regione corrisponde alla N-esima riga del blocco.")
        }
    }
}

/// Box di un singolo marker luci (4.9): intestazione `[MM:SS.cc — Nome]` e campo di testo multilinea.
private struct MarkerTextBox: View {
    @ObservedObject var model: QLabSyncModel
    let marker: QLabMarker

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle()
                    .fill(QLabPalette.color(for: marker.kind))
                    .frame(width: 8, height: 8)
                Text("[\(QLabTime.format(marker.time)) — \(marker.label.isEmpty ? "Marker" : marker.label)]")
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if !model.hasLyrics(marker.id) {
                    Text("strumentale · nessun testo")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
            BufferedTextEditor(text: Binding(
                get: { model.lyrics(for: marker.id) },
                set: { model.setLyrics($0, for: marker.id) }
            ))
            .font(.system(.body, design: .monospaced))
            .scrollContentBackground(.hidden)
            .frame(minHeight: 64, maxHeight: 150)
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.28)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.white.opacity(0.10)))
        }
    }
}
