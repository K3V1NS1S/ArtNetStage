import SwiftUI
import AppKit

/// Contenuto della finestra macOS indipendente «ArtNet Stage — QLab» (v4.6).
///
/// Usa gli stessi oggetti condivisi della finestra principale (`AppViewModel`, `PatchManager`, `ArtNetServer`, `SceneModel`),
/// passati come `@EnvironmentObject` dalla scena `Window` in `ArtNetStageApp`. Tutto il modulo QLab (audio, waveform,
/// marker, genere, luci con le loro opzioni, pacchetto per l'IA) vive solo qui. Le luci non sono comandate da questa
/// finestra: arrivano da QLab 5 via Art-Net nello stesso `DMXStore` letto dalla viewport 3D della finestra principale,
/// quindi le due finestre, affiancate, restano sincronizzate in tempo reale senza ridimensionamenti.
struct QLabWindowView: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("blackoutUI") private var blackout = false

    var body: some View {
        ZStack {
            WindowBackdrop(section: .qlab, blackout: blackout)
            QLabSyncView(model: vm.qlab, onShowStage: { vm.showMainWindow() })
                .sectionStyled(.qlab)
                .frame(maxWidth: 1100)                 // su finestre molto larghe il contenuto resta leggibile
                .frame(maxWidth: .infinity)
        }
        .frame(minWidth: 760, minHeight: 620)
        .background(WindowAccessor { vm.qlabWindow = $0 })
        .preferredColorScheme(.dark)
        .onDisappear { vm.qlab.stop() }        // chiudendo la finestra la riproduzione dell'audio si ferma
    }
}
