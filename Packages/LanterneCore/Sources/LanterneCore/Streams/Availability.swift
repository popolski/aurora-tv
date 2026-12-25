import Foundation

public enum Availability: String, Sendable, Codable {
    /// Au moins une source prête à lire.
    case available
    /// Tous les addons ont répondu, sans source prête.
    case unavailable
    /// Un addon n'a pas répondu et les autres n'ont rien : on ne peut pas conclure.
    case unknown
}

/// Un titre est-il vraiment lisible avec les addons installés ? Demande aux addons de flux ;
/// s'arrête à la première source prête. Réponses gardées un jour (6 h si rien n'est trouvé).
public actor AvailabilityChecker {
    static let storeKey = "availability.v1"
    static let availableTTL: TimeInterval = 86_400
    static let unavailableTTL: TimeInterval = 6 * 3600
    static let limit = 1500

    private struct Entry: Codable {
        var ok: Bool
        var until: Date
    }

    private let aggregator: AddonAggregator
    private let store: any KeyValueStore
    private var entries: [String: Entry]

    public init(aggregator: AddonAggregator, store: any KeyValueStore) {
        self.aggregator = aggregator
        self.store = store
        self.entries = store.decode([String: Entry].self, forKey: Self.storeKey) ?? [:]
    }

    /// Une source compte si elle se lit tout de suite : ni hors cache, ni CAM masquée, ni message
    /// d'un addon présenté comme une vidéo (« aucune source prête… »), qui n'annonce ni définition,
    /// ni taille, ni nom de fichier.
    static func isReady(_ source: RankedSource, hideCam: Bool) -> Bool {
        guard let playable = source.playability.playable, playable.fit != .unlikely else { return false }
        let t = source.traits
        if t.debridUncached || (hideCam && t.sourceQuality == .cam) { return false }
        return t.resolution != nil || t.sizeBytes != nil || source.stream.behaviorHints.filename != nil
    }

    public func check(_ meta: MetaItem, addons: [AddonDescriptor], streamingServer: URL? = nil, hideCam: Bool = true,
                      now: Date = Date()) async -> Availability {
        let key = "\(meta.type):\(meta.id):\(Self.signature(addons, streamingServer))"
        if let entry = entries[key], entry.until > now { return entry.ok ? .available : .unavailable }
        let result = await ask(meta, addons: addons, streamingServer: streamingServer, hideCam: hideCam, now: now)
        guard result != .unknown, !Task.isCancelled else { return result }
        let ok = result == .available
        entries[key] = Entry(ok: ok, until: now.addingTimeInterval(ok ? Self.availableTTL : Self.unavailableTTL))
        if entries.count > Self.limit { entries = entries.filter { $0.value.until > now } }
        store.encode(entries, forKey: Self.storeKey)
        return result
    }

    private func ask(_ meta: MetaItem, addons: [AddonDescriptor], streamingServer: URL?, hideCam: Bool, now: Date) async -> Availability {
        var ids = [meta.defaultVideoID ?? meta.id]
        if meta.type == ContentType.series {
            let aggregator = self.aggregator
            let detail: MetaItem?
            do {
                detail = try await withDeadline(seconds: 12) {
                    try await aggregator.meta(type: meta.type, id: meta.id, addons: addons)
                }
            } catch {
                return .unknown
            }
            let episodes = (detail?.videos ?? [])
                .filter { ($0.season ?? 0) > 0 && $0.isReleased(asOf: now) }
                .sorted { ($0.season ?? 0, $0.episode ?? 0) < ($1.season ?? 0, $1.episode ?? 0) }
            guard let last = episodes.last, let first = episodes.first else { return .unavailable }
            ids = first.id == last.id ? [last.id] : [last.id, first.id]
        }
        var unanswered = false
        for id in ids {
            for await outcome in aggregator.streams(type: meta.type, id: id, addons: addons) {
                switch outcome.result {
                case .success(let streams):
                    let ready = streams.enumerated().contains { index, stream in
                        Self.isReady(SourceRanker.analyze(stream, addon: outcome.addon, addonIndex: 0, indexInAddon: index,
                                                          streamingServer: streamingServer), hideCam: hideCam)
                    }
                    if ready { return .available }
                case .failure:
                    unanswered = true
                }
            }
            if Task.isCancelled { return .unknown }
        }
        return unanswered ? .unknown : .unavailable
    }

    /// Empreinte des addons (FNV-1a) : leurs adresses contiennent des clés, elles ne sont pas gardées.
    private static func signature(_ addons: [AddonDescriptor], _ server: URL?) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for text in addons.map(\.transportURL.absoluteString).sorted() + [server?.absoluteString ?? ""] {
            for byte in Array(text.utf8) + [10] { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        }
        return String(hash, radix: 16)
    }
}
