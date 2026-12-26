import UIKit
import SwiftUI
import LanterneCore

/// Vue transparente focalisable qui capte la télécommande quand aucune
/// surcouche interactive n'est ouverte. Elle est **sœur** des surcouches (et
/// non leur parente) : sur tvOS, une vue focalisable empêche ses sous-vues de
/// recevoir le focus, ce qui bloquerait le panneau Audio/Sous-titres.
final class RemoteCatcherView: UIView {
    override var canBecomeFocused: Bool { true }
}

/// Contrôleur du lecteur : vue de rendu du moteur, surcouche de sous-titres,
/// surcouche d'interface SwiftUI, gestion de la Siri Remote.
///
/// Commandes :
/// - clic central / Lecture-Pause : lecture ↔ pause (ou validation d'un déplacement) ;
///   pendant une intro ou un résumé connus, le clic central saute le passage ;
/// - clic à gauche/droite du pavé : −/+ intervalle de saut ;
/// - gauche/droite maintenu : retour/avance rapide qui accélère (×8 → ×128),
///   la lecture reprend au point atteint au relâchement ;
/// - touches ⏪/⏩ d'une télécommande de TV : voir `RemoteCommands` ;
/// - balayage horizontal : déplacement dans la vidéo, validé par un clic ;
/// - bas : panneau Audio / Sous-titres / Sources / Infos ; haut : affiche l'interface ;
/// - Menu : ferme le panneau, annule le déplacement, masque le bandeau (même en pause),
///   puis ferme le lecteur.
final class PlayerViewController: UIViewController {
    let session: PlayerSession
    private let root = UIView()
    private let catcher = RemoteCatcherView()
    private var engineView: UIView
    private let subtitleHost: UIHostingController<SubtitleLayer>
    private let overlayHost: UIHostingController<PlayerOverlay>
    private var pan: UIPanGestureRecognizer?
    private var swipes: [UISwipeGestureRecognizer] = []
    private var started = false
    /// Appui gauche/droite en cours : au-delà de 0,45 s, il devient un défilement rapide.
    private var holdTask: Task<Void, Never>?
    private var heldArrow: UIPress.PressType?
    private let skipInterval: TimeInterval
    private var focusTask: Task<Void, Never>?
    /// Appui qui a annulé la mise en veille : son relâchement est ignoré.
    private var swallowedPress: UIPress.PressType?

    init(session: PlayerSession, skipInterval: TimeInterval) {
        self.session = session
        self.skipInterval = skipInterval
        self.engineView = session.engine.renderView
        self.subtitleHost = UIHostingController(rootView: SubtitleLayer(session: session))
        self.overlayHost = UIHostingController(rootView: PlayerOverlay(session: session))
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) non pris en charge") }

    override func loadView() {
        root.backgroundColor = .black
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        install(engineView)
        catcher.frame = root.bounds
        catcher.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        catcher.backgroundColor = .clear
        root.addSubview(catcher)
        for host in [subtitleHost, overlayHost] as [UIViewController] {
            addChild(host)
            host.view.backgroundColor = .clear
            host.view.frame = root.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            root.addSubview(host.view)
            host.didMove(toParent: self)
        }
        subtitleHost.view.isUserInteractionEnabled = false

        #if os(tvOS)
        // Pavé tactile de la Siri Remote. Sur iPad, tout passe par les commandes à l'écran.
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.cancelsTouchesInView = false
        pan.delegate = self
        root.addGestureRecognizer(pan)
        self.pan = pan
        // Balayages verticaux (convention du lecteur Apple) : bas = panneau, haut = interface.
        for direction in [UISwipeGestureRecognizer.Direction.down, .up] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipe(_:)))
            swipe.direction = direction
            swipe.cancelsTouchesInView = false
            swipe.delegate = self
            root.addGestureRecognizer(swipe)
            swipes.append(swipe)
        }
        // Menu : un geste, et non les appuis bruts ni `onExitCommand`. Ces deux voies dépendent de
        // l'élément qui a le focus ; quand rien ne l'avait, le geste « retour » de tvOS
        // (UIPresentationController) fermait le lecteur à leur place. Posé sur la vue du lecteur,
        // celui-ci passe avant.
        let menu = UITapGestureRecognizer(target: self, action: #selector(handleMenu))
        menu.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
        root.addGestureRecognizer(menu)
        #endif

        session.onFocusContextChange = { [weak self] in self?.updateFocusTarget() }
        session.onEngineViewChange = { [weak self] view in self?.replaceEngineView(view) }
    }

    #if os(iOS)
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    #endif

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !started {
            started = true
            session.start()
        }
        updateFocusTarget()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        focusTask?.cancel()
        // Filet de sécurité : toute disparition du lecteur libère le moteur.
        if isBeingDismissed || isMovingFromParent || presentingViewController == nil {
            session.closeAfterDisappearing()
        }
    }

    private func install(_ view: UIView) {
        view.frame = root.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        root.insertSubview(view, at: 0)
    }

    private func replaceEngineView(_ view: UIView) {
        engineView.removeFromSuperview()
        engineView = view
        install(view)
    }

    // MARK: Focus

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        session.needsInteractiveOverlay ? [overlayHost] : [catcher]
    }

    private func updateFocusTarget() {
        pan?.isEnabled = !session.needsInteractiveOverlay
        for swipe in swipes { swipe.isEnabled = !session.needsInteractiveOverlay }
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        focusTask?.cancel()
        guard session.needsInteractiveOverlay else { return }
        // Le panneau n'est dessiné qu'au passage suivant : demandé trop tôt, le focus ne va nulle part.
        focusTask = Task { [weak self] in
            for delay in [60, 120, 250, 400] {
                try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000)
                guard let self, !Task.isCancelled, !self.overlayHasFocus else { return }
                self.setNeedsFocusUpdate()
                self.updateFocusIfNeeded()
            }
        }
    }

    private var overlayHasFocus: Bool {
        guard let item = UIFocusSystem.focusSystem(for: root)?.focusedItem else { return false }
        return (item as AnyObject) !== catcher
    }

    // MARK: Télécommande

    @objc private func handleMenu() {
        if session.cancelSleepFadeIfNeeded() { return }
        session.handleBack()
        updateFocusTarget()
    }

    private func handles(_ type: UIPress.PressType) -> Bool {
        if session.needsInteractiveOverlay { return false }
        switch type {
        case .select, .playPause, .leftArrow, .rightArrow, .upArrow, .downArrow: return true
        default: return false
        }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.first?.type == .menu { return }  // voir `handleMenu`
        if let press = presses.first, session.cancelSleepFadeIfNeeded() {
            swallowedPress = press.type
            return
        }
        if presses.first?.type == swallowedPress { swallowedPress = nil }
        guard let press = presses.first, handles(press.type) else {
            super.pressesBegan(presses, with: event)
            return
        }
        switch press.type {
        case .leftArrow, .rightArrow:
            // Le saut part au relâchement ; maintenu, l'appui lance le défilement rapide.
            let type = press.type
            heldArrow = type
            holdTask?.cancel()
            holdTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard let self, !Task.isCancelled, self.heldArrow == type else { return }
                self.session.startShuttle(forward: type == .rightArrow)
            }
        default:
            break
        }
    }

    /// Fin d'appui gauche/droite : saut simple, ou validation du défilement rapide.
    private func releaseArrow(_ type: UIPress.PressType, cancelled: Bool) {
        guard heldArrow == type else { return }
        holdTask?.cancel()
        holdTask = nil
        heldArrow = nil
        if session.isShuttling {
            session.stopShuttle(commit: true)
        } else if !cancelled {
            session.seek(by: type == .rightArrow ? skipInterval : -skipInterval)
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.first?.type == .menu { return }
        if let press = presses.first, press.type == swallowedPress {
            swallowedPress = nil
            return
        }
        guard let press = presses.first, handles(press.type) else {
            super.pressesEnded(presses, with: event)
            return
        }
        switch press.type {
        case .leftArrow, .rightArrow:
            releaseArrow(press.type, cancelled: false)
        case .select:
            if session.scrubTarget != nil {
                session.commitScrub()
            } else if session.activeSkip != nil {
                session.skipActive()  // bouton « Passer l'intro » affiché : OK saute
            } else {
                session.togglePlayPause()
            }
        case .playPause:
            session.togglePlayPause()
        case .downArrow:
            session.touch()
            session.panel = .tracks
        case .upArrow:
            session.touch()
        default:
            break
        }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.first?.type == .menu { return }
        guard let press = presses.first, handles(press.type) else {
            super.pressesCancelled(presses, with: event)
            return
        }
        if press.type == .leftArrow || press.type == .rightArrow { releaseArrow(press.type, cancelled: true) }
    }

    @objc private func handleSwipe(_ gesture: UISwipeGestureRecognizer) {
        if session.cancelSleepFadeIfNeeded() { return }
        guard !session.needsInteractiveOverlay, session.scrubTarget == nil else { return }
        if gesture.direction == .down {
            session.touch()
            session.panel = .tracks
        } else {
            session.touch()
        }
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard !session.needsInteractiveOverlay, !session.isShuttling, root.bounds.width > 0 else { return }
        let translation = gesture.translation(in: root)
        switch gesture.state {
        case .began:
            // Le déplacement ne démarre qu'au premier mouvement horizontal franc.
            break
        case .changed:
            // Ignore les mouvements essentiellement verticaux (réservés aux balayages haut/bas).
            guard abs(translation.x) > abs(translation.y) * 1.5 else { return }
            if session.scrubTarget == nil { session.beginScrub() }
            session.updateScrub(fraction: Double(translation.x / root.bounds.width))
        default:
            break
        }
    }
}

extension PlayerViewController: UIGestureRecognizerDelegate {
    /// Le balayage horizontal (déplacement) et les balayages verticaux coexistent.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

/// Présentation UIKit du lecteur, plein écran, par-dessus l'interface SwiftUI.
///
/// Un `fullScreenCover` SwiftUI garde la main sur le focus : les préférences de
/// focus du contrôleur UIKit étaient ignorées et la télécommande n'atteignait pas
/// le lecteur. Un contrôleur présenté par UIKit dispose de son propre contexte de
/// focus ; à sa fermeture, tvOS rend le focus à l'élément SwiftUI d'origine.
@MainActor
enum PlayerPresenter {
    private static weak var current: PlayerViewController?

    /// Écrit la position de la lecture en cours, s'il y en a une.
    static func savePosition() async { await current?.session.savePosition() }

    static func present(_ context: PlaybackContext, app: AppModel) {
        guard current == nil, let presenter = ScreenPresenter.topViewController() else {
            LogChannel("player").warning("présentation du lecteur impossible (déjà ouvert ou fenêtre absente)")
            return
        }
        let session = PlayerSession(context: context, app: app)
        let controller = PlayerViewController(session: session, skipInterval: app.settings.playback.skipInterval)
        controller.modalPresentationStyle = .fullScreen
        session.onClose = { [weak controller, weak app, weak session] in
            let followUp = session?.followUp
            current = nil
            if let controller, controller.presentingViewController != nil {
                // La suite choisie sur l'écran de fin attend que le lecteur ait quitté l'écran.
                controller.dismiss(animated: true) {
                    switch followUp {
                    case .play(let meta): app?.quickPlay(meta)
                    case .sheet(let meta): app?.pendingRoute = .meta(meta)
                    case nil: break
                    }
                }
            }
            app?.playbackDidEnd()
        }
        current = controller
        presenter.present(controller, animated: true)
    }
}
