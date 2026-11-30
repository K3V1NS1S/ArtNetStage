import SwiftUI
import AppKit

/// Contenuto della finestra macOS indipendente «ArtNet Stage — QLab» (v4.6).
///
/// Usa gli stessi oggetti condivisi della finestra principale (`AppViewModel`, `PatchManager`, `ArtNetServer`, `SceneModel`),
/// passati come `@EnvironmentObject` dalla scena `Window` in `ArtNetStageApp`. Tutto il modulo QLab (audio, waveform,
/// marker, genere, luci con le loro opzioni, pacchetto per l'IA) vive solo qui. Le luci non sono comandate da questa
/// finestra: arrivano da QLab 5 via Art-Net nello stesso `DMXStore` letto dalla viewport 3D della finestra principale,
/// quindi le due finestre, affiancate, restano sincronizzate in tempo reale senza ridimensionamenti.
///
/// 4.7: barra del titolo trasparente (lo sfondo sale fino al bordo superiore, semafori integrati) e contenuto a
/// larghezza e altezza piene, senza limiti fissi, anche a schermo intero; la forma d'onda cresce con l'altezza.
struct QLabWindowView: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("blackoutUI") private var blackout = false

    /// Altezza della barra superiore integrata (semafori + titolo).
    private static let headerHeight: CGFloat = 38

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                WindowBackdrop(section: .qlab, blackout: blackout)
                VStack(spacing: 0) {
                    header
                    QLabSyncView(model: vm.qlab, waveformHeight: waveformHeight(for: geo.size.height))
                        .sectionStyled(.qlab)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .ignoresSafeArea()
        .frame(minWidth: 760, minHeight: 620)
        .background(WindowAccessor { window in
            vm.qlabWindow = window
            guard let window else { return }
            // Titlebar trasparente e integrata con lo sfondo (4.7): il contenuto passa sotto i semafori.
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
        })
        .preferredColorScheme(.dark)
        .onDisappear { vm.qlab.stop() }        // chiudendo la finestra la riproduzione dell'audio si ferma
    }

    /// Forma d'onda: 240 pt nelle finestre piccole, fino a 520 pt in quelle alte o a schermo intero.
    private func waveformHeight(for windowHeight: CGFloat) -> CGFloat {
        min(max(windowHeight * 0.30, 240), 520)
    }

    /// Spazio per i semafori, titolo e area di trascinamento della finestra.
    private var header: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: 62, height: 1)          // semafori della finestra
            Image(systemName: "music.note.list")
                .foregroundStyle(PanelSection.qlab.theme.accent)
            Text(QLabWindow.title)
                .font(.system(.headline, design: .rounded).weight(.bold))
                .foregroundStyle(.white.opacity(0.92))
            Spacer()
        }
        .padding(.horizontal, 12)
        .frame(height: Self.headerHeight)
        .background(WindowDragArea())
    }
}
