import SwiftUI
import LanterneCore

/// Une seule ligne d'informations : « ★ 8,5 · 2024 · Science-fiction · 2 h 46 ». N'affiche que ce
/// qui existe ; perd ses détails plutôt que d'être coupée si la place manque.
struct FactsRow: View {
    let meta: MetaItem
    var reviews: ReviewScores?
    var genres = 1
    /// Écrans qui mélangent films et séries : signale les séries.
    var showsKind = false

    private enum Fact {
        case score(String)
        case text(String)
        case review(String, source: String)
        case cinema(String)
    }

    private func facts(genres count: Int, withReviews: Bool) -> [Fact] {
        var out: [Fact] = []
        if let score = FactLine.score(meta.imdbRating) { out.append(.score(score)) }
        if showsKind, meta.type == ContentType.series { out.append(.text("Série")) }
        out += FactLine.facts(meta, genres: count).map(Fact.text)
        if withReviews {
            if let tomato = reviews?.tomatometer { out.append(.review("\(tomato) %", source: "Rotten Tomatoes")) }
            if let score = reviews?.metascore { out.append(.review("\(score)", source: "Metacritic")) }
        }
        if let cinema = meta.cinemaLabel { out.append(.cinema(cinema)) }
        return out
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(facts(genres: genres, withReviews: true))
            line(facts(genres: 1, withReviews: true))
            line(facts(genres: 1, withReviews: false))
        }
        .font(.manrope(24, .semibold))
        .foregroundStyle(Color.white.opacity(0.76))
        .shadow(color: .black.opacity(0.4), radius: 6)
        .accessibilityElement(children: .combine)
    }

    private func line(_ facts: [Fact]) -> some View {
        HStack(spacing: 14) {
            ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                if index > 0 { Text("·").opacity(0.55).accessibilityHidden(true) }
                view(for: fact)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    @ViewBuilder private func view(for fact: Fact) -> some View {
        switch fact {
        case .score(let score):
            HStack(spacing: 8) {
                Image(systemName: "star.fill").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.star)
                Text(score).font(.manrope(24, .bold)).foregroundStyle(Color.white.opacity(0.92))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Note IMDb \(score)"))
        case .text(let text):
            Text(text)
        case .review(let score, let source):
            HStack(spacing: 8) {
                Text(score).font(.manrope(24, .bold)).foregroundStyle(Color.white.opacity(0.92))
                Text(source).opacity(0.85)
            }
        case .cinema(let label):
            Label(label, systemImage: "popcorn").labelStyle(TightLabelStyle()).foregroundStyle(Theme.accent)
        }
    }
}
