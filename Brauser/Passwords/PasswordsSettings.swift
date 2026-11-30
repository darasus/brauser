import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings › Passwords: what Brauser has saved, and importing from another password manager.
struct PasswordsSettings: View {
    @State private var search = ""
    @State private var importing = false
    @State private var message: String?
    @State private var revealed: Set<UUID> = []
    @State private var deleting: Deletion?

    private var vault: PasswordVault { .shared }

    private enum Deletion: Identifiable {
        case login(SavedLogin), passkey(SavedPasskey)
        var id: UUID {
            switch self { case .login(let l): l.id; case .passkey(let p): p.id }
        }
        var title: String {
            switch self {
            case .login(let l): "Delete the password for \(l.username.isEmpty ? l.site : "\(l.username) on \(l.site)")?"
            case .passkey(let p): "Delete the passkey for \(p.label) on \(p.rpID)?"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let problem = vault.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            if vault.isEmpty {
                empty
            } else {
                list
            }
            Divider()
            HStack {
                if let message {
                    Text(message).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Button("Import Passwords…") { importing = true }
            }
            .padding(12)
        }
        .frame(width: 620, height: 460)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            importFile(result)
        }
        .confirmationDialog(deleting?.title ?? "", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { item in
            Button("Delete", role: .destructive) {
                switch item {
                case .login(let login): vault.delete(login)
                case .passkey(let passkey): vault.delete(passkey)
                }
            }
        } message: { item in
            if case .passkey = item {
                Text("You won't be able to sign in with it any more. This can't be undone.")
            } else {
                Text("This can't be undone.")
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "key.fill")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text("No saved passwords yet")
                .font(.title3.weight(.semibold))
            Text("When you sign in to a site, Brauser offers to save the password, and fills it in next time. Passkeys you create are kept here too.\n\nComing from another password manager? Export a CSV file from it (Chrome, Safari, 1Password, Bitwarden and Firefox all can) and import it.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        let query = search.lowercased()
        let logins = vault.logins
            .filter { query.isEmpty || $0.site.contains(query) || $0.username.lowercased().contains(query) }
            .sorted { ($0.site, $0.username) < ($1.site, $1.username) }
        let passkeys = vault.passkeys
            .filter { query.isEmpty || $0.rpID.contains(query) || $0.label.lowercased().contains(query) }
            .sorted { ($0.rpID, $0.label) < ($1.rpID, $1.label) }
        return List {
            if !passkeys.isEmpty {
                Section("Passkeys") {
                    ForEach(passkeys) { passkey in
                        HStack(spacing: 10) {
                            Image(systemName: "person.badge.key.fill").foregroundStyle(.secondary).frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(passkey.rpID).font(.body.weight(.medium))
                                Text(passkey.label).font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Menu {
                                Button("Copy Username") { copy(passkey.label) }
                                Divider()
                                Button("Delete…", role: .destructive) { deleting = .passkey(passkey) }
                            } label: { Image(systemName: "ellipsis.circle") }
                                .menuStyle(.borderlessButton)
                                .menuIndicator(.hidden)
                                .fixedSize()
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            Section("Passwords") {
                ForEach(logins) { login in
                    HStack(spacing: 10) {
                        Image(systemName: "key.fill").foregroundStyle(.secondary).frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(login.site).font(.body.weight(.medium))
                            Text(login.username.isEmpty ? "No username" : login.username)
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(revealed.contains(login.id) ? login.password : "••••••••")
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                            .foregroundStyle(.secondary)
                        Menu {
                            Button(revealed.contains(login.id) ? "Hide Password" : "Show Password") { toggle(login) }
                            Button("Copy Password") { copyPassword(login) }
                            Button("Copy Username") { copy(login.username) }
                            Divider()
                            Button("Delete…", role: .destructive) { deleting = .login(login) }
                        } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .searchable(text: $search, placement: .toolbar, prompt: "Search")
    }

    private func toggle(_ login: SavedLogin) {
        if revealed.contains(login.id) {
            revealed.remove(login.id)
            return
        }
        Task {
            if await vault.verify("show your password for \(login.site)") { revealed.insert(login.id) }
        }
    }

    private func copyPassword(_ login: SavedLogin) {
        Task {
            guard await vault.verify("copy your password for \(login.site)") else { return }
            copy(login.password)
            message = "Copied. The clipboard is cleared in a minute."
            let count = NSPasteboard.general.changeCount
            try? await Task.sleep(for: .seconds(60))
            if NSPasteboard.general.changeCount == count { NSPasteboard.general.clearContents() }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func importFile(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let count = try vault.importCSV(text)
            message = count == 0 ? "Nothing new in that file." : "Imported \(count) password\(count == 1 ? "" : "s"). You can delete the CSV file now: it isn't encrypted."
        } catch {
            message = error.localizedDescription
        }
    }
}
