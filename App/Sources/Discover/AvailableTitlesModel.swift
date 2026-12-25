import Foundation
import Observation
import LanterneCore

/// Garde d'une liste de titres ceux que les addons proposent vraiment. La vérification avance par
/// petits lots, dans l'ordre de la liste, et s'arrête quand assez de titres sont prêts à défiler :
/// chaque titre demande une réponse à tous les addons de flux.
@MainActor
@Observable
final class AvailableTitlesModel {
    private(set) var titles: [MetaItem] = []
    private(set) var isChecking = false
    private(set) var checked = 0
    private(set) var total = 0
    /// Titres pour lesquels un addon n'a pas répondu (non affichés, faute de certitude).
    private(set) var unanswered = 0

    @ObservationIgnored private var items: [MetaItem] = []
    @ObservationIgnored private var addons: [URL] = []
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Titres trouvés par étape et titres vérifiés en même temps.
    private let step: Int
    private let parallel: Int

    /// Par défaut : trois rangées de la grille Films ou Séries.
    init(step: Int = 18, parallel: Int = 5) {
        self.step = step
        self.parallel = parallel
    }

    func start(_ list: [MetaItem], app: AppModel) {
        let current = app.installedAddons.map(\.transportURL)
        guard list.map(\.id) != items.map(\.id) || current != addons else { return }
        items = list
        addons = current
        retry(app: app)
    }

    func retry(app: AppModel) {
        task?.cancel()
        task = nil
        titles = []
        checked = 0
        unanswered = 0
        total = items.count
        isChecking = false
        loadMore(app: app)
    }

    func loadMore(app: AppModel) {
        guard !isChecking, checked < items.count else { return }
        isChecking = true
        let goal = titles.count + step
        let checker = app.availability
        let installed = app.installedAddons
        let server = app.settings.playback.streamingServer
        let hideCam = app.settings.sources.hideCam
        task = Task { [weak self] in
            while let self, self.checked < self.items.count, self.titles.count < goal {
                let batch = Array(self.items[self.checked..<min(self.checked + self.parallel, self.items.count)])
                let answers = await withTaskGroup(of: (Int, Availability).self) { group in
                    for (index, meta) in batch.enumerated() {
                        group.addTask {
                            // Titre de la playlist : lu par le NAS, les addons ne le connaissent pas.
                            if PlaylistAddon.owns(meta.id) { return (index, .available) }
                            return (index, await checker.check(meta, addons: installed, streamingServer: server, hideCam: hideCam))
                        }
                    }
                    var all: [Int: Availability] = [:]
                    for await (index, answer) in group { all[index] = answer }
                    return all
                }
                guard !Task.isCancelled else { return }
                self.titles += batch.enumerated().filter { answers[$0.offset] == .available }.map(\.element)
                self.unanswered += answers.values.count { $0 == .unknown }
                self.checked += batch.count
            }
            self?.isChecking = false
        }
    }
}
