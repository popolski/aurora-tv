import SwiftUI
import LanterneCore

/// Lecture directe d'un titre, sans passer par la fiche ni par la liste des sources : reprise
/// depuis « Continuer à regarder », touche Lecture/Pause sur une affiche, « Lire » d'un menu.
///
/// Reprend la dernière source utilisée dès qu'un addon la propose, sinon la meilleure une fois
/// tous les addons entendus (règles dans `SourceRanker.directChoice`, testées).
@MainActor
@Observable
final class QuickLaunch {
    enum Phase: Equatable {
        case searching(String)
        case failed(String)
    }

    private(set) var meta: MetaItem
    private(set) var phase: Phase = .searching("Ouverture…")
    private(set) var request: SourcesRoute?
    private(set) var resumePosition: TimeInterval?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let log = LogChannel("lecture")

    init(meta: MetaItem) { self.meta = meta }

    func start(app: AppModel, onReady: @escaping (PlaybackContext) -> Void) {
        guard task == nil else { return }
        task = Task { [weak self] in
            guard let self, let request = await self.makeRequest(app: app), !Task.isCancelled else { return }
            self.request = request
            self.phase = .searching("Recherche de la source…")
            let sources = SourcesModel(request: request)
            sources.load(app: app)
            await sources.refreshPosition(app: app)
            self.resumePosition = sources.startPosition
            let started = Date()
            while !Task.isCancelled {
                let waited = Date().timeIntervalSince(started)
                if let source = sources.directChoice(settings: app.settings, waited: waited) {
                    self.log.info("source \(source.addonName) choisie en \(String(format: "%.1f", waited)) s\(sources.isPrevious(source) ? " (la même que la dernière fois)" : "")")
                    var context = await sources.playbackContext(for: source, app: app)
                    guard !Task.isCancelled else { return }
                    if !sources.isFinished { context.lateAlternatives = sources.remaining(settings: app.settings) }
                    onReady(context)
                    return
                }
                if sources.isFinished {
                    self.phase = .failed(sources.raw.isEmpty ? "Vos addons ne proposent aucune source pour ce titre."
                                                             : "Aucune des \(sources.raw.count) sources trouvées n'est prête à être lue.")
                    return
                }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            sources.cancel()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    /// Fiche complète (épisodes, titre), puis vidéo à lire.
    private func makeRequest(app: AppModel) async -> SourcesRoute? {
        let preview = meta
        let aggregator = app.aggregator, addons = app.addons
        let detail = try? await withDeadline(seconds: 8) {
            try await aggregator.meta(type: preview.type, id: preview.id, addons: addons)
        }
        guard !Task.isCancelled else { return nil }
        if let detail { meta = preview.merged(withDetail: detail) }
        let item = await app.library.item(meta.id)
        let watched = await app.library.watchedVideoIDs(itemID: meta.id, videos: meta.videos)
        guard let target = NextEpisode.playTarget(meta: meta, item: item, watched: watched) else {
            phase = .failed("Aucun épisode disponible pour cette série.")
            return nil
        }
        return SourcesRoute(meta: meta, videoID: target.videoID, video: target.video, autoPlay: false)
    }
}

/// Écran d'attente de la lecture directe : le titre, son image, et de quoi renoncer ou choisir.
struct LaunchView: View {
    let launch: QuickLaunch
    let close: () -> Void
    /// Ferme cet écran puis ouvre une page (fiche ou sources) dans l'onglet affiché.
    let open: (Route) -> Void
    @FocusState private var mainFocused: Bool

    private var meta: MetaItem { launch.meta }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Theme.backgroundDeep.ignoresSafeArea()
            RemoteImage(url: meta.background ?? meta.poster, maxPixel: 1920, placeholder: { Color.clear })
                .blur(radius: meta.background == nil ? 40 : 0)
                .backdropFill()
                .ignoresSafeArea()
            LinearGradient(stops: [.init(color: Theme.backgroundDeep.opacity(0.1), location: 0),
                                   .init(color: Theme.backgroundDeep.opacity(0.35), location: 0.4),
                                   .init(color: Theme.backgroundDeep.opacity(0.95), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 26) {
                TitleLogo(title: meta.name, url: meta.displayLogo, nonLatinOrigin: meta.nonLatinOrigin, maxWidth: 780, maxHeight: 240,
                          font: .heroTitle)
                if let episode {
                    Text(episode).font(.sectionTitle).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
                status
                buttons.padding(.top, 10)
            }
            .frame(maxWidth: 1300, alignment: .leading)
            .padding(.horizontal, Theme.horizontalMargin)
            .padding(.bottom, 110)
        }
        .defaultFocus($mainFocused, true)
        .onBackCommand(perform: close)
        .onDisappear { launch.cancel() }
        .preferredColorScheme(.dark)
    }

    private var episode: String? {
        guard let video = launch.request?.video else { return nil }
        let text = [video.episodeCode, video.title.isEmpty ? nil : video.title].compactMap { $0 }.joined(separator: " · ")
        return text.isEmpty ? nil : text
    }

    @ViewBuilder private var status: some View {
        switch launch.phase {
        case .searching(let message):
            HStack(spacing: 18) {
                ProgressView().tint(Theme.accent)
                Text(resume.map { "\(message) Reprise à \($0)." } ?? message).font(.bodyLarge).foregroundStyle(Theme.textSecondary)
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle").font(.bodyLarge).foregroundStyle(Theme.textSecondary)
        }
    }

    private var resume: String? { launch.resumePosition.map(TimeFormat.clock) }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: 20) {
            if case .failed = launch.phase {
                Button("Fermer", action: close).buttonStyle(PillButtonStyle(prominent: true)).focused($mainFocused)
                Button("Voir la fiche") { open(.meta(meta)) }.buttonStyle(PillButtonStyle())
            } else {
                Button("Annuler", action: close).buttonStyle(PillButtonStyle()).focused($mainFocused)
            }
            if let request = launch.request {
                Button("Choisir la source") { open(.sources(request)) }.buttonStyle(PillButtonStyle())
            }
        }
        .focusGroup()
    }
}

/// Présentation UIKit, comme le lecteur : contexte de focus propre, et focus rendu à l'affiche
/// d'origine à la fermeture.
@MainActor
enum LaunchPresenter {
    private static weak var current: UIViewController?

    static func present(_ meta: MetaItem, app: AppModel) {
        ScreenPresenter.whenSettled { top in
            guard current == nil, app.playback == nil, !app.isTrailerPresented else { return }
            let launch = QuickLaunch(meta: meta)
            let screen = Screen()
            let view = LaunchView(launch: launch,
                                  close: { screen.dismiss {} },
                                  open: { route in screen.dismiss { app.pendingRoute = route } })
                .tvCanvas()
            let controller = UIHostingController(rootView: view)
            controller.view.backgroundColor = .black
            controller.modalPresentationStyle = .fullScreen
            controller.modalTransitionStyle = .crossDissolve
            screen.controller = controller
            current = controller
            top.present(controller, animated: true) {
                if screen.didOpen() { launch.start(app: app) { context in screen.dismiss { app.play(context) } } }
            }
        }
    }

    /// UIKit ignore la fermeture d'un écran encore en train de s'ouvrir (Menu pressé aussitôt) :
    /// elle est alors mise de côté jusqu'à la fin de l'animation.
    private final class Screen {
        weak var controller: UIViewController?
        private var isOpen = false
        private var isClosing = false
        private var queued: (() -> Void)?

        /// Faux si la fermeture a été demandée pendant l'ouverture (elle est faite maintenant).
        func didOpen() -> Bool {
            isOpen = true
            guard let queued else { return true }
            self.queued = nil
            dismiss(then: queued)
            return false
        }

        func dismiss(then completion: @escaping () -> Void) {
            guard !isClosing else { return }
            guard isOpen else {
                if queued == nil { queued = completion }
                return
            }
            isClosing = true
            LaunchPresenter.current = nil
            guard let controller, controller.presentingViewController != nil else { completion(); return }
            controller.dismiss(animated: false, completion: completion)
        }
    }
}

/// Contrôleur au premier plan, pour présenter le lecteur, une bande-annonce ou la lecture directe.
@MainActor
enum ScreenPresenter {
    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    /// Un menu contextuel qui se referme reste un instant au premier plan : présenter sur lui
    /// ferait disparaître le nouvel écran avec lui. On attend qu'il soit parti (2 s au plus).
    static func whenSettled(_ action: @escaping (UIViewController) -> Void) {
        Task {
            for _ in 0..<40 {
                if let top = topViewController(), !top.isBeingDismissed, !top.isBeingPresented,
                   !String(describing: type(of: top)).contains("ContextMenu") {
                    action(top)
                    return
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            LogChannel("app").warning("écran non présenté : un autre est resté au premier plan")
        }
    }
}
