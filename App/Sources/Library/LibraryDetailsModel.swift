import Foundation
import Observation
import LanterneCore

/// Fiches des titres de Ma liste, nécessaires pour trier par note ou par durée (la bibliothèque
/// ne garde que le nom et l'affiche). Chaque fiche est demandée une fois par lancement.
@MainActor
@Observable
final class LibraryDetailsModel {
    private(set) var known: [String: MetaItem] = [:]
    private(set) var done = 0
    private(set) var total = 0
    private(set) var isLoading = false
    @ObservationIgnored private var asked: Set<String> = []

    func missing(in items: [LibraryItem]) -> Int { items.count { !asked.contains($0.id) || (isLoading && known[$0.id] == nil) } }

    func load(_ items: [LibraryItem], app: AppModel) {
        let todo = items.filter { !asked.contains($0.id) }
        guard !isLoading, !todo.isEmpty else { return }
        asked.formUnion(todo.map(\.id))
        done = 0
        total = todo.count
        isLoading = true
        let aggregator = app.aggregator, addons = app.addons
        Task {
            for start in stride(from: 0, to: todo.count, by: 6) {
                let batch = todo[start..<min(start + 6, todo.count)]
                let answers = await withTaskGroup(of: (String, MetaItem?).self) { group in
                    for item in batch {
                        group.addTask {
                            let meta = try? await withDeadline(seconds: 6) {
                                try await aggregator.meta(type: item.type, id: item.id, addons: addons)
                            }
                            return (item.id, meta)
                        }
                    }
                    var out: [String: MetaItem] = [:]
                    for await (id, meta) in group { out[id] = meta }
                    return out
                }
                known.merge(answers) { _, new in new }
                done += batch.count
            }
            isLoading = false
        }
    }
}
