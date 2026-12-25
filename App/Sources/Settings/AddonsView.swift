import SwiftUI
import LanterneCore

struct AddonsView: View {
    @Environment(AppModel.self) private var app
    @State private var newURL = ""
    @State private var installing = false
    @State private var message: String?
    @State private var pendingRemoval: URL?

    var body: some View {
        SettingsPage(title: "Addons") {
            SettingsGroup(title: "Ajouter un addon", help: "Collez l'adresse du manifeste (y compris les addons configurés). L'adresse est conservée dans le trousseau car elle peut contenir des clés personnelles.") {
                SettingsField(title: "Adresse du manifeste") {
                    TextField("https://…/manifest.json", text: $newURL)
                        .textContentType(.URL)
                        .autocorrectionDisabled()
                        .onSubmit { install() }
                }
                SettingsAction(title: installing ? "Vérification du manifeste…" : "Installer l'addon") { install() }
                    .disabled(installing || newURL.trimmingCharacters(in: .whitespaces).isEmpty)
                if let message { SettingsNote(text: message) }
            }
            SettingsGroup(title: "Addons installés",
                          help: app.session == nil
                              ? "L'ordre détermine la priorité pour les fiches et l'ordre des sources."
                              : "Connecté : la liste suit votre compte Stremio à chaque synchronisation. Les addons ajoutés ici restent locaux à cette Apple TV.") {
                ForEach(app.addonStatuses) { status in
                    AddonRow(status: status,
                             onToggle: { Task { await app.registry.setEnabled(status.entry.transportURL, !status.entry.enabled) } },
                             onUp: { Task { await app.registry.move(status.entry.transportURL, by: -1) } },
                             onDown: { Task { await app.registry.move(status.entry.transportURL, by: 1) } },
                             onRemove: { pendingRemoval = status.entry.transportURL })
                }
                SettingsAction(title: "Actualiser les manifestes", help: "Relit la description de chaque addon (nouveaux catalogues, nouvelle version).") {
                    Task {
                        await app.addonClient.clearCache()
                        await app.registry.refreshManifests(force: true)
                    }
                }
            }
        }
        .confirmationDialog("Retirer cet addon ?", isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } })) {
            Button("Retirer", role: .destructive) {
                if let url = pendingRemoval { Task { await app.registry.remove(url) } }
                pendingRemoval = nil
            }
            Button("Annuler", role: .cancel) { pendingRemoval = nil }
        }
    }

    private func install() {
        let input = newURL
        guard !input.trimmingCharacters(in: .whitespaces).isEmpty, !installing else { return }
        installing = true
        message = nil
        Task {
            do {
                let descriptor = try await app.registry.install(input)
                message = "« \(descriptor.manifest.name) » installé."
                newURL = ""
            } catch let error as AddonURLError {
                message = switch error {
                case .unsupportedScheme: "Seules les adresses http(s) et stremio:// sont acceptées."
                default: "Adresse invalide."
                }
            } catch {
                message = "Échec : \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
            }
            installing = false
        }
    }
}

private struct AddonRow: View {
    let status: AddonRegistry.Status
    let onToggle: () -> Void
    let onUp: () -> Void
    let onDown: () -> Void
    let onRemove: () -> Void

    private var originLabel: String {
        switch status.entry.origin {
        case .defaults: "Par défaut"
        case .account: "Compte"
        case .local: "Local"
        }
    }

    private var name: String { status.manifest?.name ?? status.entry.transportURL.host ?? "Addon" }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onToggle) {
                HStack(spacing: 22) {
                    Image(systemName: status.entry.enabled ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 28, weight: .semibold)).frame(width: 44).opacity(status.entry.enabled ? 1 : 0.5)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(name).font(.manrope(26, .bold)).lineLimit(1)
                        Text(detail).font(.manrope(19, .semibold)).lineLimit(1).opacity(0.62)
                        if let note = status.ignoredNote {
                            Text(note).font(.manrope(19, .semibold)).lineLimit(1).opacity(0.62)
                        } else if let failure = status.failure {
                            Label(failure, systemImage: "exclamationmark.triangle.fill").font(.manrope(19, .bold)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(ListRowButtonStyle())
            .settingsHelp(name)
            Button(action: onUp) { Image(systemName: "chevron.up") }
                .buttonStyle(ListRowButtonStyle(isIcon: true))
                .settingsHelp(name, "Monter : cet addon passe avant les autres pour les fiches et les sources.")
                .accessibilityLabel(Text("Monter \(name)"))
            Button(action: onDown) { Image(systemName: "chevron.down") }
                .buttonStyle(ListRowButtonStyle(isIcon: true))
                .settingsHelp(name, "Descendre dans l'ordre des addons.")
                .accessibilityLabel(Text("Descendre \(name)"))
            Button(action: onRemove) { Image(systemName: "trash") }
                .buttonStyle(ListRowButtonStyle(isIcon: true, destructive: true))
                .settingsHelp(name, "Retirer cet addon (une confirmation est demandée).")
                .accessibilityLabel(Text("Retirer \(name)"))
        }
        .focusGroup()
    }

    private var detail: String {
        var parts = [originLabel, status.entry.transportURL.host ?? "?"]
        if let m = status.manifest {
            parts.append("v\(m.version)")
            let resources = m.resources.map(\.name).filter { $0 != "addon_catalog" }
            if !resources.isEmpty { parts.append(resources.joined(separator: ", ")) }
        }
        return parts.joined(separator: " · ")
    }
}
