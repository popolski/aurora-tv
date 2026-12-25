import Foundation

/// Libellés lisibles d'une source : ce qui compte pour choisir (définition, langue, image),
/// puis les détails, puis le nom du fichier. Rien n'est affiché deux fois ni inventé.
extension StreamTraits {
    /// « VF », « VF + VO », « VOSTFR », « Anglais »… ; `nil` si l'addon n'annonce aucune langue.
    public var languageLabel: String? {
        let french = frenchVariant == "VFQ" ? "VF québécoise" : "VF"
        let hasVF = frenchVariant != nil || (hasFrench && !isVOSTFR)
        if hasVF {
            let others = isMultiAudio || audioLanguages.contains { $0 != "fr" }
            return others ? "\(french) + VO" : french
        }
        if isVOSTFR { return "VOSTFR" }
        if isMultiAudio { return "Plusieurs langues" }
        guard let first = audioLanguages.first else { return nil }
        return audioLanguages.count > 1 ? "Plusieurs langues" : LanguageCode.displayName(first)
    }

    /// Meilleur format d'image annoncé, en toutes lettres.
    public var pictureLabel: String? {
        if hdr.contains(.dolbyVision) { return HDRFormat.dolbyVision.label }
        if hdr.contains(.hdr10Plus) { return HDRFormat.hdr10Plus.label }
        return hdr.isEmpty ? nil : "HDR"
    }

    /// « TrueHD Atmos 7.1 » : premier codec annoncé, Atmos, canaux.
    public var audioLabel: String? {
        let parts = [audioCodecs.first?.label, atmos ? "Atmos" : nil, audioChannels].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

extension RankedSource {
    /// « 4K · VF · Dolby Vision » ; `nil` si rien n'est annoncé (message d'un addon, nom libre).
    public var headline: String? {
        let parts = [traits.resolution?.label, traits.languageLabel, traits.pictureLabel].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Provenance, codec, son et taille : une seule fois chacun. Le nombre de partages ne compte
    /// que pour un torrent (un lien de débrideur ou direct n'en dépend pas).
    public var details: [String] {
        var out = [traits.sourceQuality.label, traits.videoCodec?.label, traits.audioLabel, traits.sizeLabel].compactMap { $0 }
        if case .viaStreamingServer = playability, let seeders = traits.seeders { out.append("\(seeders) partages") }
        return out
    }

    /// Nom du fichier, sans les symboles (taille, partages…) qui le suivent parfois.
    public var technicalName: String {
        if let name = stream.behaviorHints.filename?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return name }
        let raw = title
        guard let cut = raw.firstIndex(where: { "💾👤⚙🌐📦🔎🎥🎧".contains($0) }) else { return raw }
        let short = raw[..<cut].trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? raw : short
    }
}
