import SwiftUI
import LanterneCore

struct SourcesView: View {
    @Environment(AppModel.self) private var app
    @State private var model: SourcesModel
    @State private var unplayableMessage: String?
    @State private var filter = SourceFilter()
    @Namespace private var focusNamespace
    @FocusState private var focusedSource: String?
    @State private var didAutoFocus = false

    init(request: SourcesRoute) {
        _model = State(initialValue: SourcesModel(request: request))
    }

    private var ranked: [RankedSource] { model.ranked(settings: app.settings) }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 30) {
                header
                addonChips
                if !ranked.isEmpty {
                    SourceFilterBar(filter: $filter, sources: ranked)
                }
                content
            }
            .padding(.horizontal, Theme.horizontalMargin)
            .padding(.top, Platform.isTV ? 84 : 50)
            .padding(.bottom, 50)
        }
        // La barre d'onglets est masquée ici : la place qui lui est réservée laissait un grand vide.
        .ignoresSafeArea(edges: Platform.isTV ? .top : [])
        .screenBackground()
        // Le focus arrive sur la première source (et non sur les filtres) : OK lance la lecture.
        .focusScopeOnTV(focusNamespace)
        // Les sources arrivent après l'ouverture de l'écran : le focus est alors placé
        // une fois sur la première, pour que OK lance la lecture (et non un filtre).
        .onChange(of: filter.apply(ranked).first?.id) { _, first in
            guard !didAutoFocus, let first else { return }
            didAutoFocus = true
            focusedSource = first
        }
        .task {
            model.load(app: app)
            await model.refreshPosition(app: app)
        }
        // De retour du lecteur : l'en-tête annonce la nouvelle position.
        .onChange(of: app.libraryRevision) { _, _ in
            Task { await model.refreshPosition(app: app) }
        }
        // Pas pendant la lecture : au retour, la liste serait restée incomplète.
        .onDisappear { if app.playback == nil { model.cancel() } }
        .onChange(of: model.isFinished) { _, finished in
            guard finished, let best = model.autoPlayCandidate(settings: app.settings) else { return }
            play(best)
        }
        .alert("Source non lisible", isPresented: Binding(get: { unplayableMessage != nil }, set: { if !$0 { unplayableMessage = nil } })) {
            Button("OK", role: .cancel) { unplayableMessage = nil }
        } message: {
            Text(unplayableMessage ?? "")
        }
    }

    // MARK: En-tête

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Sources").font(.screenTitle).foregroundStyle(Theme.textPrimary)
                Text(subtitle).font(.meta).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Spacer()
            Menu {
                Picker("Tri", selection: Binding(get: { app.settings.sources.sortMode },
                                                 set: { app.settings.sources.sortMode = $0 })) {
                    ForEach(SourceSortMode.allCases) { Text($0.label).tag($0) }
                }
                Picker("Langue", selection: Binding(get: { app.settings.sources.language },
                                                    set: { app.settings.sources.language = $0 })) {
                    ForEach(SourceLanguagePreference.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Masquer les CAM/TS", isOn: Binding(get: { app.settings.sources.hideCam },
                                                           set: { app.settings.sources.hideCam = $0 }))
                Toggle("Masquer les sources non lisibles", isOn: Binding(get: { app.settings.sources.hideUnplayable },
                                                                         set: { app.settings.sources.hideUnplayable = $0 }))
            } label: {
                Label(app.settings.sources.sortMode.label, systemImage: "arrow.up.arrow.down")
            }
            .menuStyle(.button)
            .buttonStyle(PillButtonStyle())
        }
        .focusGroup()
    }

    private var subtitle: String {
        var parts = [model.request.meta.name]
        if let video = model.request.video {
            if let code = video.episodeCode { parts.append(code) }
            if !video.title.isEmpty { parts.append(video.title) }
        }
        if let start = model.startPosition { parts.append("reprise à \(TimeFormat.clock(start))") }
        return parts.joined(separator: " · ")
    }

    private var addonChips: some View {
        HStack(spacing: 14) {
            ForEach(model.addonStatuses) { status in
                HStack(spacing: 8) {
                    switch status.state {
                    case .loading:
                        ProgressView().scaleEffect(0.6).frame(width: 22, height: 22)
                    case .done:
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
                    case .failed:
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger)
                    }
                    Text(chipText(status)).lineLimit(1)
                }
                .font(.manrope(20, .semibold))
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Capsule().fill(Theme.surface))
            }
        }
    }

    private func chipText(_ status: SourcesModel.AddonStatus) -> String {
        switch status.state {
        case .loading: return status.name
        case .done(let count, let duration): return "\(status.name) · \(count) · \(String(format: "%.1f s", locale: Locale(identifier: "fr_FR"), duration))"
        case .failed(let message): return "\(status.name) · \(message)"
        }
    }

    // MARK: Liste

    @ViewBuilder private var content: some View {
        let all = ranked
        let list = filter.apply(all)
        if !all.isEmpty && list.isEmpty {
            MessageView(systemImage: "line.3.horizontal.decrease.circle", title: "Aucune source pour ces filtres",
                        message: "\(all.count) source(s) au total.", actionTitle: "Effacer les filtres") { filter = SourceFilter() }
        } else if model.addonStatuses.isEmpty && model.raw.isEmpty {
            MessageView(systemImage: "antenna.radiowaves.left.and.right.slash", title: "Aucun addon de flux",
                        message: "Aucun addon installé ne fournit de sources pour ce contenu. Ajoutez un addon de flux dans Réglages › Addons.")
        } else if list.isEmpty && model.isFinished {
            MessageView(systemImage: "film.stack", title: "Aucune source trouvée",
                        message: model.raw.isEmpty ? "Les addons n'ont renvoyé aucun flux pour cette vidéo."
                                                   : "Des sources existent mais sont masquées par vos filtres (CAM, non lisibles).")
        } else {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(Array(list.enumerated()), id: \.element.id) { index, source in
                    Button {
                        select(source)
                    } label: {
                        SourceRow(source: source, isBest: index == 0 && source.playability.isPlayable,
                                  wasUsed: model.isPrevious(source))
                    }
                    .buttonStyle(RowButtonStyle())
                    .defaultFocusPreferred(index == 0, in: focusNamespace)
                    .focused($focusedSource, equals: source.id)
                    .accessibilityIdentifier("source.\(index)")
                }
                if !model.isFinished {
                    HStack(spacing: 16) {
                        ProgressView()
                        Text("Recherche en cours…").font(.meta).foregroundStyle(Theme.textTertiary)
                    }
                    .padding(.top, 10)
                }
            }
            .focusGroup()
        }
    }

    private func select(_ source: RankedSource) {
        if case .unsupported(let reason) = source.playability {
            unplayableMessage = reason
            return
        }
        play(source)
    }

    private func play(_ source: RankedSource) {
        Task { app.play(await model.playbackContext(for: source, app: app)) }
    }
}

/// Ligne de source : l'essentiel en grand (« 4K · VF · Dolby Vision »), les détails en dessous,
/// le nom du fichier en petit. Ce sont des informations annoncées par l'addon, non vérifiées.
struct SourceRow: View {
    let source: RankedSource
    let isBest: Bool
    let wasUsed: Bool

    private var t: StreamTraits { source.traits }

    var body: some View {
        HStack(alignment: .center, spacing: 26) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 14) {
                    Text(source.headline ?? source.title)
                        .font(.manrope(30, .heavy)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    if isBest { Badge(text: "Recommandée", tint: Theme.accent, announced: false) }
                    if wasUsed { Badge(text: "Déjà utilisée", tint: Theme.success, announced: false) }
                    if t.debridUncached { Badge(text: "Hors cache") }
                }
                if !source.details.isEmpty {
                    Text(source.details.joined(separator: "  ·  "))
                        .font(.manrope(22, .semibold)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
                if let small {
                    Text(small).font(.manrope(18, .medium)).foregroundStyle(Theme.textTertiary)
                        .lineLimit(source.headline == nil ? 2 : 1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 20)
            VStack(alignment: .trailing, spacing: 8) {
                Text(source.addonName).font(.manrope(21, .bold)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                if let debrid = t.debrid {
                    Label(debrid.label, systemImage: "bolt.fill").labelStyle(TightLabelStyle())
                        .font(.manrope(19, .heavy))
                        .foregroundStyle(t.debridCached ? Theme.success : Theme.textSecondary)
                        .lineLimit(1)
                }
                playabilityLabel
            }
            .frame(maxWidth: 300, alignment: .trailing)
        }
        .opacity(source.playability.isPlayable ? 1 : 0.55)
        .accessibilityElement(children: .combine)
    }

    /// Nom du fichier ; pour une source sans information reconnue, le reste de son texte.
    private var small: String? { source.headline == nil ? source.subtitle : source.technicalName }

    @ViewBuilder private var playabilityLabel: some View {
        switch source.playability {
        case .direct(let p):
            Label(p.fit.label, systemImage: p.fit == .native ? "checkmark.seal" : "cpu").labelStyle(TightLabelStyle())
                .font(.manrope(19, .bold))
                .foregroundStyle(p.fit >= .needsFFmpeg ? Theme.success : Theme.textTertiary)
        case .viaStreamingServer:
            Label("Serveur de streaming", systemImage: "server.rack").labelStyle(TightLabelStyle())
                .font(.manrope(19, .bold)).foregroundStyle(Theme.textSecondary)
        case .unsupported:
            Label("Non lisible", systemImage: "nosign").labelStyle(TightLabelStyle())
                .font(.manrope(19, .bold)).foregroundStyle(Theme.danger)
        }
    }
}
