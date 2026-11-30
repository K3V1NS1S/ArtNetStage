import Foundation
import Combine

/// Voce dell'elenco dei progetti recenti (v4.7): percorso, segnalibro (per ritrovare il file se viene spostato) e i
/// metadati mostrati nella schermata di avvio.
struct RecentProject: Codable, Identifiable, Hashable {
    var id = UUID()
    var path: String
    /// Segnalibro macOS (security-scoped quando disponibile); nil se non è stato possibile crearlo.
    var bookmark: Data?
    var name: String
    /// Data dell'ultimo salvataggio / apertura registrata, usata se il file non è più leggibile.
    var modified: Date
    /// Numero di luci in catena al momento dell'ultimo salvataggio / apertura.
    var lightCount: Int

    /// URL attuale del file: prima il segnalibro (segue spostamenti e rinomine), altrimenti il percorso salvato.
    func resolvedURL() -> URL {
        if let bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale) {
                return url
            }
        }
        return URL(fileURLWithPath: path)
    }

    /// Vero se il file esiste ancora.
    var exists: Bool { FileManager.default.fileExists(atPath: resolvedURL().path) }

    /// Data di ultima modifica del file se leggibile, altrimenti quella registrata.
    var lastModified: Date {
        let url = resolvedURL()
        if let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate { return d }
        return modified
    }
}

/// Progetti recenti (v4.7), persistiti in `UserDefaults` come JSON. I più recenti stanno in cima; massimo 12 voci.
final class RecentProjectsStore: ObservableObject {
    @Published private(set) var items: [RecentProject]

    private static let key = "recentProjects.v1"
    private static let limit = 12

    init() {
        // Nessuna assegnazione `@Published` dopo la creazione: il valore iniziale è letto qui.
        items = Self.read()
    }

    private static func read() -> [RecentProject] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([RecentProject].self, from: data) else { return [] }
        return list
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    /// Registra (o riporta in cima) un file aperto o salvato.
    func register(url: URL, lightCount: Int) {
        let path = url.standardizedFileURL.path
        let bookmark = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        let name = url.deletingPathExtension().lastPathComponent
        var list = items
        let previousID = list.first(where: { $0.path == path })?.id
        list.removeAll { $0.path == path }
        var entry = RecentProject(path: path, bookmark: bookmark, name: name, modified: Date(), lightCount: lightCount)
        if let previousID { entry.id = previousID }
        list.insert(entry, at: 0)
        items = Array(list.prefix(Self.limit))
        persist()
    }

    /// Toglie una voce dall'elenco (il file non viene toccato).
    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        persist()
    }

    /// Toglie le voci il cui file non esiste più.
    func removeMissing() {
        items.removeAll { !$0.exists }
        persist()
    }

    /// Aggiorna il segnalibro di una voce se il file è stato ritrovato in un altro percorso.
    func refresh(_ item: RecentProject, at url: URL, lightCount: Int) {
        register(url: url, lightCount: lightCount)
    }
}
