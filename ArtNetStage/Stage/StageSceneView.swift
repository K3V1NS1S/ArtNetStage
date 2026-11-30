import SwiftUI
import SceneKit

/// SCNView con controlli camera personalizzati: la camera è il rig `pivot → pitch → camera` di `StageController`.
///
/// - click sinistro + trascinamento: orbita (yaw/pitch, orizzonte sempre orizzontale)
/// - click destro, oppure ⇧ / ⌥ + trascinamento: pan sul piano del palco
/// - rotellina, due dita sul trackpad (scroll) o pizzico: zoom
/// - click senza trascinamento: seleziona fixture/oggetto (hitTest); doppio click: vista 3/4
/// - Gumball (con un elemento selezionato): un click su una freccia o su un arco blocca l'orbita della camera
///   e vincola il trascinamento a quel solo asse. Il movimento è continuo; solo tenendo premuto ⇧ (Shift) lo
///   spostamento va a passi di 10 cm e la rotazione a passi di 15°
final class StageSCNView: SCNView {
    weak var controller: StageController?

    private var downPoint: CGPoint = .zero
    private var travel: CGFloat = 0
    private var panning = false
    /// Vero mentre si trascina il Gumball: orbita e pan sono sospesi.
    private var gizmoDragging = false

    override var acceptsFirstResponder: Bool { true }

    // MARK: Pausa del rendering quando la finestra non è visibile (v4.1)
    // Il viewport 3D è sempre accanto alla barra laterale, in ogni scheda: lo si ferma solo quando la finestra è
    // ridotta nel Dock, coperta o su un altro Space, e riparte subito appena torna visibile.

    private var occlusionObserver: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let o = occlusionObserver {
            NotificationCenter.default.removeObserver(o)
            occlusionObserver = nil
        }
        guard let window else { return }
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] _ in
            self?.updatePausedState()
        }
        updatePausedState()
    }

    /// Pausa richiesta dall'interfaccia (v4.2): la scheda QLab a tutta finestra nasconde la viewport.
    var userPaused = false {
        didSet { if userPaused != oldValue { updatePausedState() } }
    }

    private func updatePausedState() {
        let visible = window?.occlusionState.contains(.visible) ?? true
        let run = visible && !userPaused
        // Pausa totale: né loop né rendering continuo, così la GPU resta libera per l'interfaccia.
        if rendersContinuously != run { rendersContinuously = run }
        if isPlaying != run { isPlaying = run }
    }

    deinit {
        if let o = occlusionObserver { NotificationCenter.default.removeObserver(o) }
    }

    private func isPanModifier(_ event: NSEvent) -> Bool {
        event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.option)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        downPoint = convert(event.locationInWindow, from: nil)
        travel = 0
        panning = isPanModifier(event)
        gizmoDragging = false

        // Prima di tutto il hitTest sul Gumball: se colpito, la camera orbitale resta bloccata.
        if let c = controller, let handle = c.gizmoHandle(at: downPoint, in: self),
           c.beginGizmoDrag(handle, at: downPoint, in: self) {
            gizmoDragging = true
            return
        }
        if event.clickCount == 2 { controller?.setPreset(.threeQuarter) }
    }

    override func mouseDragged(with event: NSEvent) {
        if gizmoDragging {
            let p = convert(event.locationInWindow, from: nil)
            controller?.updateGizmoDrag(to: p, snap: event.modifierFlags.contains(.shift))
            return
        }
        let dx = Double(event.deltaX)
        let dy = Double(event.deltaY)
        travel += abs(event.deltaX) + abs(event.deltaY)
        if panning || isPanModifier(event) {
            controller?.pan(dx: dx, dy: dy)
        } else {
            controller?.orbit(dx: dx, dy: dy)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if gizmoDragging {
            // Rilascio: si toglie il vincolo d'asse e i controlli della camera tornano normali.
            gizmoDragging = false
            controller?.endGizmoDrag()
            return
        }
        // Un click senza trascinamento (e non un doppio click) seleziona l'elemento sotto il puntatore.
        if travel < 4, event.clickCount == 1, !panning, !isPanModifier(event) {
            controller?.pick(at: downPoint, in: self)
        }
    }

    override func rightMouseDragged(with event: NSEvent) {
        controller?.pan(dx: Double(event.deltaX), dy: Double(event.deltaY))
    }

    override func otherMouseDragged(with event: NSEvent) {
        controller?.pan(dx: Double(event.deltaX), dy: Double(event.deltaY))
    }

    override func scrollWheel(with event: NSEvent) {
        if isPanModifier(event) {
            controller?.pan(dx: Double(event.scrollingDeltaX), dy: Double(event.scrollingDeltaY))
            return
        }
        let delta = Double(event.scrollingDeltaY)
        if delta == 0 { return }
        if event.hasPreciseScrollingDeltas {
            // Trackpad: delta in pixel, quindi un passo più fine.
            controller?.zoom(factor: exp(-delta * 0.008))
        } else {
            // Rotellina del mouse: delta a scatti.
            controller?.zoom(factor: pow(0.9, delta))
        }
    }

    override func magnify(with event: NSEvent) {
        controller?.zoom(factor: 1 - Double(event.magnification))
    }
}

struct StageSceneView: NSViewRepresentable {
    let controller: StageController
    /// Vero = rendering fermo (viewport nascosta).
    var paused: Bool = false

    func makeNSView(context: Context) -> StageSCNView {
        let view = StageSCNView(frame: .zero, options: nil)
        view.controller = controller
        view.scene = controller.scene
        view.pointOfView = controller.cameraNode
        view.delegate = controller
        // v2.1: sfondo trasparente, così dietro il palco 3D si vede lo sfondo colorato unico della finestra.
        view.backgroundColor = NSColor.clear
        view.wantsLayer = true
        view.layer?.isOpaque = false
        view.layer?.backgroundColor = NSColor.clear.cgColor
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        view.allowsCameraControl = false     // la camera è gestita dal rig personalizzato (niente rollio)
        view.isPlaying = true                // loop continuo: serve per leggere il DMX a ogni frame
        view.rendersContinuously = true
        view.userPaused = paused
        return view
    }

    func updateNSView(_ nsView: StageSCNView, context: Context) {
        nsView.userPaused = paused
    }
}
