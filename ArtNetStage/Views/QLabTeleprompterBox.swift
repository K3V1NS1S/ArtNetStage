import SwiftUI
import AppKit

/// «Testo / Teleprompter per Marker» (v4.9): un box per ciascun marker della traccia (automatici e personalizzati),
/// nello stesso ordine cronologico dell'elenco. L'elenco si aggiorna da solo quando si aggiunge, sposta, rinomina o
/// elimina un marker. Box vuoto = sezione strumentale: lo script spegne il testo precedente e lascia lo schermo nero.
struct QLabTeleprompterBox: View {
    @ObservedObject var model: QLabSyncModel
    @AppStorage("qlabTeleprompterOpen") private var expanded = true

    private var sortedMarkers: [QLabMarker] { model.markers.sorted { $0.time < $1.time } }

    var body: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Incolla sotto ogni marker il testo (e/o gli accordi) di quella sezione. Lascia vuoto il box nelle parti strumentali (Intro, Assolo, Finale): lì il testo precedente si ferma e lo schermo resta nero fino al marker successivo con testo.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    optionsRow

                    if sortedMarkers.isEmpty {
                        Text("Nessun marker: importa una traccia o aggiungi marker nella sezione A, qui compariranno i box del testo.")
                            .font(.caption)
                            .foregroundColor(.orange)
                    } else {
                        ForEach(sortedMarkers) { marker in
                            MarkerTextBox(model: model, marker: marker)
                        }
                    }

                    HStack(spacing: 10) {
                        Button { model.copyTextCueScript() } label: {
                            Label("Copia Script Text Cue QLab 5", systemImage: "text.badge.checkmark")
                                .font(.callout.weight(.semibold))
                        }
                        .buttonStyle(GlassButtonStyle(prominent: true))
                        .disabled(sortedMarkers.isEmpty)
                        Text(summary)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Spacer(minLength: 0)
                    }
                    Text("Lo script crea in QLab 5 un Group Cue in modalità Timeline: un Text Cue per ogni marker con testo (pre wait = tempo del marker) e uno Stop Cue sul testo precedente, così non si sovrappongono. Incollalo in Script Editor ed eseguilo con il workspace aperto.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 8)
            } label: {
                Label("Testo / Teleprompter per Marker", systemImage: "text.alignleft")
                    .font(.headline)
            }
            .padding(6)
        }
    }

    private var summary: String {
        let withText = sortedMarkers.filter { model.hasLyrics($0.id) }.count
        return "\(withText) con testo · \(sortedMarkers.count - withText) strumentali"
    }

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
}

/// Box di un singolo marker: intestazione `[MM:SS.cc — Nome]` e campo di testo multilinea.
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
