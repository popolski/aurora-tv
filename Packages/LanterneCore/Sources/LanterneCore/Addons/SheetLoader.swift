import Foundation

/// Fiches prêtes à afficher. La première réponse d'un addon n'a parfois ni résumé ni logo : elle
/// est complétée par les autres addons et par TMDB (service du NAS), sans jamais être remplacée.
public struct SheetLoader: Sendable {
    let aggregator: AddonAggregator
    let addons: [AddonDescriptor]
    let discovery: DiscoveryClient
    let server: URL?
    /// Attente maximale des compléments : ils sont utiles, pas indispensables.
    let patience: TimeInterval

    public init(aggregator: AddonAggregator, addons: [AddonDescriptor], discovery: DiscoveryClient, server: URL?,
                patience: TimeInterval = 2.5) {
        self.aggregator = aggregator
        self.addons = addons
        self.discovery = discovery
        self.server = server
        self.patience = patience
    }

    /// Fiche complète d'un aperçu, ou `nil` si les addons n'ont pas répondu dans le délai : l'appelant
    /// montre alors l'aperçu et peut redemander.
    public func sheet(for preview: MetaItem, within seconds: TimeInterval) async -> MetaItem? {
        let aggregator = self.aggregator, addons = self.addons
        do {
            let detail = try await withDeadline(seconds: seconds) {
                try await aggregator.meta(type: preview.type, id: preview.id, addons: addons)
            }
            return await completed(detail.map(preview.merged(withDetail:)) ?? preview)
        } catch NetworkError.timeout, AddonError.network(.timeout), AddonError.network(.offline) {
            return nil
        } catch {
            // Aucun addon ne connaît ce titre (trop récent, souvent) : TMDB le décrit peut-être.
            let sheet = await completed(preview)
            return sheet.lacksPresentation ? nil : sheet
        }
    }

    /// Comble les trous d'une fiche sans résumé ou sans logo ; ce qu'elle contient déjà est gardé.
    public func completed(_ meta: MetaItem) async -> MetaItem {
        guard meta.lacksPresentation else { return meta }
        let client = aggregator.client, patience = self.patience
        // Les addons déjà interrogés répondent depuis leur cache.
        let candidates = addons.filter { $0.manifest.supports(resource: "meta", type: meta.type, id: meta.id) }
        let answers = await withTaskGroup(of: (Int, MetaItem?).self) { group in
            for (index, addon) in candidates.enumerated() {
                group.addTask {
                    (index, (try? await withDeadline(seconds: patience) { try await client.meta(addon, type: meta.type, id: meta.id) }) ?? nil)
                }
            }
            if let server {
                let discovery = self.discovery
                group.addTask {
                    (candidates.count, (try? await withDeadline(seconds: patience) {
                        await discovery.sheet(server: server, id: meta.id, type: meta.type)
                    }) ?? nil)
                }
            }
            var all: [Int: MetaItem] = [:]
            for await (index, answer) in group { all[index] = answer }
            return all
        }
        return answers.sorted { $0.key < $1.key }.reduce(meta) { sheet, more in more.value.merged(withDetail: sheet) }
    }
}

extension MetaItem {
    /// Il manque ce qui se voit le plus sur un bandeau : le résumé ou le logo.
    public var lacksPresentation: Bool { description == nil || logo == nil }
}
