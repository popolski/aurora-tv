import SwiftUI
import LanterneCore

/// Explication de la ligne qui a le focus, montrée à gauche de la page.
@MainActor
@Observable
final class SettingsHelp {
    private(set) var title: String?
    private(set) var text: String?

    func show(_ title: String, _ text: String?) {
        self.title = title
        self.text = text
    }
}

nonisolated private struct GroupHelpKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    /// Explication du groupe, pour les lignes qui n'ont pas la leur.
    nonisolated var settingsGroupHelp: String? {
        get { self[GroupHelpKey.self] }
        set { self[GroupHelpKey.self] = newValue }
    }
}

/// Page de réglages : titre et explication à gauche, groupes de lignes à droite.
struct SettingsPage<Content: View>: View {
    let title: String
    /// Texte affiché tant qu'aucune ligne n'a le focus (toujours, sur iPad).
    var intro: String?
    @ViewBuilder let content: () -> Content
    @State private var help = SettingsHelp()

    var body: some View {
        HStack(alignment: .top, spacing: 50) {
            VStack(alignment: .leading, spacing: 22) {
                Text(title)
                    .font(.manrope(60, .heavy))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 10) {
                    if let name = help.title {
                        Text(name).font(.manrope(26, .bold)).foregroundStyle(Theme.textPrimary)
                    }
                    if let text = help.title == nil ? intro : help.text {
                        Text(text).font(.manrope(24, .medium)).lineSpacing(5).foregroundStyle(Theme.textSecondary)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: help.title)
            }
            .frame(width: 560, alignment: .leading)
            .padding(.top, 46)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 40) { content() }
                    .padding(.horizontal, 30)
                    .padding(.top, 46)
                    .padding(.bottom, 80)
                    .focusGroup()
            }
            .edgeFade(top: 0.04, bottom: 0.06)
        }
        .padding(.horizontal, Theme.horizontalMargin)
        .environment(help)
        .screenBackground()
    }
}

/// Groupe de lignes sur un fond de verre. Sur l'Apple TV, l'explication s'affiche à gauche au
/// focus d'une ligne ; sur iPad, sous le groupe.
struct SettingsGroup<Content: View>: View {
    var title: String?
    var help: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title {
                Text(title).font(.manrope(24, .heavy)).foregroundStyle(Color.white.opacity(0.72)).lineLimit(1).truncationMode(.middle)
                    .padding(.leading, 20)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.white.opacity(0.08)))
            if let help, !Platform.isTV {
                Text(help).font(.manrope(21, .medium)).foregroundStyle(Theme.textTertiary).padding(.horizontal, 20)
            }
        }
        .environment(\.settingsGroupHelp, help)
    }
}

/// Contenu d'une ligne : icône, titre (et précision), valeur ou commande à droite.
struct SettingsRowLabel<Trailing: View>: View {
    var icon: String?
    let title: String
    var detail: String?
    /// Explication de la ligne : sous le titre sur iPad (sur l'Apple TV, à gauche au focus).
    var help: String?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 22) {
            if let icon { Image(systemName: icon).font(.system(size: 28, weight: .semibold)).frame(width: 44).opacity(0.85) }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.manrope(26, .bold)).lineLimit(2)
                if let detail { Text(detail).font(.manrope(20, .semibold)).lineLimit(1).opacity(0.62) }
                if let help, !Platform.isTV {
                    Text(help).font(.manrope(20, .medium)).multilineTextAlignment(.leading).opacity(0.62)
                }
            }
            Spacer(minLength: 20)
            trailing()
        }
    }
}

/// Valeur à droite d'une ligne ; suit la couleur de la ligne (sombre au focus).
struct SettingsValueText: View {
    let text: String

    var body: some View {
        Text(text).font(.manrope(23, .semibold)).lineLimit(1).truncationMode(.middle).opacity(0.62)
    }
}

private struct SettingsHelpOnFocus: ViewModifier {
    @Environment(SettingsHelp.self) private var help
    @Environment(\.settingsGroupHelp) private var groupHelp
    let title: String
    let text: String?
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .onChange(of: focused) { _, isFocused in if isFocused { help.show(title, text ?? groupHelp) } }
            // Texte qui change pendant que la ligne garde le focus (résultat d'un test…).
            .onChange(of: text ?? groupHelp) { _, new in if focused { help.show(title, new) } }
    }
}

extension View {
    /// Quand cette ligne prend le focus, son explication s'affiche à gauche de la page.
    func settingsHelp(_ title: String, _ text: String? = nil) -> some View {
        modifier(SettingsHelpOnFocus(title: title, text: text))
    }
}

/// Ligne qui ouvre une autre page.
struct SettingsLink<Destination: View>: View {
    var icon: String?
    let title: String
    var value: String?
    var help: String?
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            SettingsRowLabel(icon: icon, title: title) {
                HStack(spacing: 16) {
                    if let value { SettingsValueText(text: value) }
                    Image(systemName: "chevron.right").font(.system(size: 20, weight: .bold)).opacity(0.4)
                }
            }
        }
        .buttonStyle(ListRowButtonStyle())
        .settingsHelp(title, help)
    }
}

/// Réglage oui ou non.
struct SettingsToggle: View {
    let title: String
    @Binding var isOn: Bool
    var help: String?

    var body: some View {
        Button { isOn.toggle() } label: {
            SettingsRowLabel(title: title, help: help) { SwitchMark(isOn: isOn) }
        }
        .buttonStyle(ListRowButtonStyle())
        .settingsHelp(title, help)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(isOn ? "Activé" : "Désactivé"))
    }

    private struct SwitchMark: View {
        let isOn: Bool
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            Capsule()
                .fill(isOn ? Theme.accent : (isFocused ? Color.black.opacity(0.22) : Color.white.opacity(0.24)))
                .frame(width: 68, height: 38)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(Color.white).frame(width: 30, height: 30).padding(4)
                }
                .animation(.easeOut(duration: 0.18), value: isOn)
        }
    }
}

/// Réglage à choisir dans une liste (menu déroulant).
struct SettingsChoice<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, label: String)]
    var help: String?

    private var current: String { options.first { $0.value == selection }?.label ?? "—" }

    var body: some View {
        Menu {
            ForEach(options, id: \.value) { option in
                Button { selection = option.value } label: {
                    if option.value == selection {
                        Label(option.label, systemImage: "checkmark")
                    } else {
                        Text(option.label)
                    }
                }
            }
        } label: {
            SettingsRowLabel(title: title, help: help) {
                HStack(spacing: 14) {
                    SettingsValueText(text: current)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 19, weight: .bold)).opacity(0.45)
                }
            }
        }
        .menuStyle(.button)
        .buttonStyle(ListRowButtonStyle())
        .settingsHelp(title, help)
        .accessibilityLabel(Text("\(title), \(current)"))
    }
}

/// Ligne qui déclenche une action.
struct SettingsAction: View {
    let title: String
    var detail: String?
    var destructive = false
    var help: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsRowLabel(title: title, detail: detail, help: help) { EmptyView() }
        }
        .buttonStyle(ListRowButtonStyle(destructive: destructive))
        .settingsHelp(title, help)
    }
}

/// Information sans action. `selectable` : reçoit le focus, pour lire l'explication ou défiler.
struct SettingsInfo: View {
    let title: String
    let value: String
    var help: String?
    var selectable = false

    var body: some View {
        if selectable, Platform.isTV {
            Button {} label: { label }
                .buttonStyle(ListRowButtonStyle())
                .settingsHelp(title, help)
        } else {
            label
                .padding(.horizontal, 34)
                .frame(minHeight: 82)
                .foregroundStyle(Theme.textPrimary)
        }
    }

    private var label: some View {
        SettingsRowLabel(title: title) { SettingsValueText(text: value) }
    }
}

/// Texte d'état d'un groupe (résultat d'un test, d'un envoi…).
struct SettingsNote: View {
    let text: String
    var isError = false

    var body: some View {
        Text(text)
            .font(.manrope(22, .semibold))
            .foregroundStyle(isError ? Theme.danger : Theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 34)
            .padding(.vertical, 20)
    }
}

/// Champ de saisie du système (clavier de l'Apple TV), aligné sur les lignes.
struct SettingsField<Field: View>: View {
    let title: String
    var help: String?
    @ViewBuilder let field: () -> Field

    var body: some View {
        field()
            .font(.manrope(25, .semibold))
            .settingsHelp(title, help)
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
    }
}
