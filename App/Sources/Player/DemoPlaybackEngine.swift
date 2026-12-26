import UIKit
import LanterneCore

/// Moteur factice du mode démonstration (`-demo -lecteur-factice`) : aucune vidéo, seulement une
/// horloge et des pistes. Le simulateur de la CI n'a pas de décodeur vidéo matériel et se fige à la
/// lecture ; ce moteur permet d'y vérifier la télécommande, les panneaux et les sous-titres en image.
final class DemoPlaybackEngine: PlaybackEngine {
    let displayName = "Démonstration"
    let rendersSubtitlesItself = false
    let renderView: UIView = DemoPictureView(frame: .zero)

    private var phase: EngineSnapshot.Phase = .idle
    private var position: TimeInterval = 0
    private var startedAt: Date?
    private var audioID = 1
    private var subtitleID: Int? = 11
    private lazy var pictureCue = Self.drawPictureCue()

    private var now: TimeInterval { position + (startedAt.map { Date().timeIntervalSince($0) } ?? 0) }

    /// Pannes simulées : `-panne` coupe la première lecture après 12 s ; `-depart-ignore` commence
    /// au début quelle que soit la position demandée.
    private static let arguments = ProcessInfo.processInfo.arguments
    private static var loads = 0
    private var failsAt: Date?

    func load(_ request: EngineLoadRequest) async throws {
        Self.loads += 1
        failsAt = Self.arguments.contains("-panne") && Self.loads == 1 ? Date().addingTimeInterval(12) : nil
        position = Self.arguments.contains("-depart-ignore") ? 1 : request.startPosition ?? 60
        play()
    }

    func snapshot() -> EngineSnapshot {
        var s = EngineSnapshot()
        // Comme le vrai moteur : une panne remet l'horloge et la durée à zéro.
        if let failsAt, Date() > failsAt {
            s.phase = .failed("Connexion perdue (démonstration).")
            return s
        }
        s.phase = phase
        s.position = now
        s.duration = 7920
        s.buffered = now + 60
        s.dataReceived = phase != .idle
        s.firstFrameReady = phase != .idle
        s.audioTracks = [
            TrackDescriptor(id: 1, kind: .audio, language: "fre", codec: "eac3", channels: 6, isDefault: true),
            TrackDescriptor(id: 2, kind: .audio, language: "eng", codec: "truehd", channels: 8),
        ]
        s.subtitleTracks = [
            TrackDescriptor(id: 11, kind: .subtitle, language: "fre", title: "PGS", codec: "hdmv_pgs_subtitle"),
            TrackDescriptor(id: 12, kind: .subtitle, language: "eng", codec: "subrip"),
        ]
        s.selectedAudioID = audioID
        s.selectedSubtitleID = subtitleID
        return s
    }

    /// Piste française : une image, avec les mêmes unités que le vrai moteur. Anglaise : du texte.
    func currentCues(delay: TimeInterval) -> [DisplayCue] {
        switch subtitleID {
        case 11:
            guard let pictureCue else { return [] }
            return [DisplayCue(id: 1, body: .image(pictureCue, DisplayCue.ImagePlace(
                position: CGRect(x: 0.25, y: 0.86, width: 0.5, height: 0.06), canvas: CGSize(width: 1920, height: 1080),
                video: CGSize(width: 1920, height: 800), pixelAspect: 1)), top: false)]
        case 12:
            return [DisplayCue(id: 2, body: .text("Text subtitle", italic: false, bold: false), top: false)]
        default:
            return []
        }
    }

    func subtitleSyncLines() -> (now: TimeInterval, lines: [SubtitleSyncLine])? { (now, []) }

    func play() {
        if startedAt == nil { startedAt = Date() }
        phase = .playing
    }

    func pause() {
        position = now
        startedAt = nil
        phase = .paused
    }

    func seek(to seconds: TimeInterval) async {
        position = seconds
        if startedAt != nil { startedAt = Date() }
    }

    func selectAudio(_ id: Int) { audioID = id }
    func selectSubtitle(_ id: Int?) { subtitleID = id }
    func addExternalSubtitle(_ subtitle: SubtitleItem) -> Int? { nil }

    func stop() {
        pause()
        phase = .idle
    }

    private static func drawPictureCue() -> CGImage? {
        let size = CGSize(width: 960, height: 65)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            ("Sous-titre en image (PGS)" as NSString).draw(in: CGRect(origin: .zero, size: size), withAttributes: [
                .font: UIFont.systemFont(ofSize: 50, weight: .semibold), .foregroundColor: UIColor.white,
                .strokeColor: UIColor.black, .strokeWidth: -4, .paragraphStyle: style,
            ])
        }.cgImage
    }
}

/// Image fixe au format 2,40 : les bandes noires montrent où tombent les sous-titres.
private final class DemoPictureView: UIView {
    private let picture = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        picture.backgroundColor = UIColor(red: 0.16, green: 0.20, blue: 0.34, alpha: 1)
        addSubview(picture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) non pris en charge") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = bounds.width / 2.4
        picture.frame = CGRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height)
    }
}
