import SwiftUI
import LanterneCore

/// Actions communes à toutes les affiches : appui long (menu) et touche Lecture/Pause (lecture directe).
struct TitleActions: ViewModifier {
    @Environment(AppModel.self) private var app
    let meta: MetaItem?
    /// Titre de « Continuer à regarder » : son clic lance la lecture, la fiche passe dans le menu.
    var inProgress = false

    func body(content: Content) -> some View {
        if let meta {
            content
                .contextMenu { TitleMenu(app: app, meta: meta, inProgress: inProgress) }
                .onPlayPauseButton { app.quickPlay(meta) }
        } else {
            content
        }
    }
}

extension View {
    /// Menu d'appui long et touche Lecture/Pause pour l'affiche d'un titre.
    func titleActions(_ meta: MetaItem?, inProgress: Bool = false) -> some View {
        modifier(TitleActions(meta: meta, inProgress: inProgress))
    }
}

extension Route {
    /// Titre de la fiche visée, le cas échéant.
    var title: MetaItem? {
        if case .meta(let meta) = self { return meta }
        return nil
    }
}

private struct TitleMenu: View {
    let app: AppModel
    let meta: MetaItem
    let inProgress: Bool

    var body: some View {
        Button { app.quickPlay(meta) } label: {
            Label(inProgress ? "Reprendre" : "Lire", systemImage: "play.fill")
        }
        if inProgress {
            Button { app.pendingRoute = .meta(meta) } label: { Label("Voir la fiche", systemImage: "info.circle") }
        }
        let inList = app.libraryIDs.contains(meta.id)
        Button { app.setInLibrary(!inList, meta) } label: {
            Label(inList ? "Retirer de Ma liste" : "Ajouter à Ma liste", systemImage: inList ? "minus" : "plus")
        }
        if meta.type == ContentType.movie {
            let watched = app.watchedMovieIDs.contains(meta.id)
            Button { app.setWatched(!watched, meta) } label: {
                Label(watched ? "Marquer comme non vu" : "Marquer comme vu", systemImage: watched ? "eye.slash" : "eye")
            }
        }
        if app.settings.trailers.server != nil, !PlaylistAddon.owns(meta.id) {
            Button { app.showTrailer(meta) } label: { Label("Bande-annonce", systemImage: "film") }
        }
        if inProgress {
            Button(role: .destructive) { app.dismissFromContinueWatching(meta.id) } label: {
                Label("Retirer de « Continuer à regarder »", systemImage: "xmark")
            }
        }
    }
}
