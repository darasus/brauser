import SwiftUI

/// Saved logins and passkeys, under the sign-in field that has focus, like Safari's
/// autofill menu. Lies over the page, in the page's own coordinates.
struct AutofillMenuView: View {
    let tabID: UUID
    @State private var height: CGFloat = 120
    @State private var hovered: String?

    private var autofill: Autofill { .shared }

    var body: some View {
        GeometryReader { geometry in
            if let menu = autofill.menu, menu.tabID == tabID {
                let width = min(max(menu.field.width, 290), 380)
                let below = menu.field.maxY + 6
                let fitsBelow = below + height <= geometry.size.height - 8
                let y = fitsBelow ? below : max(8, menu.field.minY - 6 - height)
                let x = min(max(8, menu.field.minX), max(8, geometry.size.width - width - 8))
                list(menu)
                    .frame(width: width)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                    .offset(x: x, y: y)
                    .transition(.opacity.combined(with: .scale(0.97, anchor: fitsBelow ? .top : .bottom)))
            }
        }
        .animation(.easeOut(duration: 0.15), value: autofill.menu?.tabID)
        .environment(\.colorScheme, .light)
    }

    private func list(_ menu: AutofillMenu) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(menu.items.enumerated()), id: \.element.id) { index, item in
                        row(item, selected: menu.selection == index || hovered == item.id)
                            .onHover { inside in
                                hovered = inside ? item.id : (hovered == item.id ? nil : hovered)
                            }
                    }
                }
                .padding(6)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 5 * 46 + 12)
            .fixedSize(horizontal: false, vertical: true)

            Divider().padding(.horizontal, 10)
            PasswordsLink()
                .padding(6)
        }
        .glassEffect(.readable, in: .rect(cornerRadius: 16))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }

    private func row(_ item: AutofillItem, selected: Bool) -> some View {
        Button { autofill.pick(item) } label: {
            HStack(spacing: 10) {
                Image(systemName: icon(item))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title(item))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(subtitle(item))
                        .font(.system(size: 11, design: isStrong(item) ? .monospaced : .default))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 44)
            .contentShape(.rect)
            .background(selected ? Color.accentColor.opacity(0.16) : .clear, in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private func isStrong(_ item: AutofillItem) -> Bool {
        if case .strongPassword = item { return true }
        return false
    }

    private func icon(_ item: AutofillItem) -> String {
        switch item {
        case .login: "key.fill"
        case .passkey: "person.badge.key.fill"
        case .strongPassword: "key.horizontal.fill"
        }
    }

    private func title(_ item: AutofillItem) -> String {
        switch item {
        case .login(let login): login.username.isEmpty ? "No username" : login.username
        case .passkey(let passkey): passkey.label
        case .strongPassword: "Use Strong Password"
        }
    }

    private func subtitle(_ item: AutofillItem) -> String {
        switch item {
        case .login(let login): "Password · \(login.site)"
        case .passkey(let passkey): "Passkey · \(passkey.rpID)"
        case .strongPassword(let password): password
        }
    }
}

/// "Passwords…": opens Brauser's settings, where saved passwords are.
private struct PasswordsLink: View {
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif

    var body: some View {
        Button {
            Autofill.shared.closeMenu()
            #if os(macOS)
            openSettings()
            #else
            Autofill.shared.showPasswords = true
            #endif
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 24)
                Text("Passwords…")
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// "Save this password?" above the prompt, after a sign-in.
struct SaveOfferCard: View {
    let offer: SaveOffer

    private var isUpdate: Bool {
        if case .update = offer { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(isUpdate ? "Update the saved password?" : "Save this password?", systemImage: "key.fill")
                .font(.system(size: 15, weight: .semibold))
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if !isUpdate {
                    Button("Never for This Site") { Autofill.shared.neverSave() }
                }
                Spacer()
                Button("Not Now") { Autofill.shared.notNow() }
                Button(isUpdate ? "Update" : "Save") { Autofill.shared.save() }
                    .buttonStyle(.glassProminent)
            }
            .buttonStyle(.glass)
        }
        .padding(20)
    }

    private var detail: String {
        let account = offer.username.isEmpty ? offer.site : "\(offer.username) on \(offer.site)"
        return isUpdate
            ? "Brauser will use the new password for \(account)."
            : "For \(account). Brauser fills it in next time, after \(Device.unlockName)."
    }
}

/// A site asked for a passkey and there's more than one account.
struct PasskeyChoiceCard: View {
    let choice: PasskeyChoice

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Sign in to \(choice.rpID) with a passkey", systemImage: "person.badge.key.fill")
                .font(.system(size: 15, weight: .semibold))
            VStack(spacing: 6) {
                ForEach(choice.passkeys) { passkey in
                    Button { Autofill.shared.finishChoice(passkey) } label: {
                        HStack {
                            Text(passkey.label).font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Text(passkey.created, format: .dateTime.day().month().year())
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.readable.interactive(), in: .capsule)
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { Autofill.shared.finishChoice(nil) }
                    .buttonStyle(.glass)
            }
        }
        .padding(20)
    }
}
