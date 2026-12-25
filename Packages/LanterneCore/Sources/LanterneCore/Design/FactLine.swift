import Foundation

/// Informations d'un titre sur une seule ligne : « 2024 · Science-fiction · 2 h 46 ».
public enum FactLine {
    /// Seulement ce qui est connu ; `genres` : nombre de genres au plus.
    public static func facts(_ meta: MetaItem, genres: Int) -> [String] {
        let names = meta.genres.prefix(genres).map(Localize.genre)
        // « Science-fiction, aventure » : la majuscule au premier seulement.
        let genre = names.enumerated().map { $0.offset == 0 ? $0.element : $0.element.lowercased() }.joined(separator: ", ")
        return [meta.displayYear, genre.isEmpty ? nil : genre, meta.runtimeLabel].compactMap { $0 }
    }

    /// « 2 h 46 », « 2 h », « 52 min » ; `nil` sous une minute.
    public static func duration(_ seconds: TimeInterval?) -> String? {
        guard let seconds, seconds.isFinite, seconds >= 60 else { return nil }
        let minutes = Int(seconds) / 60
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(String(format: "%02d", minutes % 60))"
    }

    /// « reste 1 h 52 », si la durée du titre est connue.
    public static func remaining(position: TimeInterval, runtime: TimeInterval?) -> String? {
        guard let runtime else { return nil }
        return duration(runtime - position).map { "reste \($0)" }
    }
}

extension FactLine {
    /// Note affichable : « 7.4 » → « 7,4 » ; ignore les valeurs vides, nulles ou hors échelle.
    public static func score(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), let value = Double(raw), value > 0, value <= 10 else { return nil }
        return String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }
}
