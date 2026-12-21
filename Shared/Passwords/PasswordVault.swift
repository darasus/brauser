import CryptoKit
import Foundation
import LocalAuthentication
import Observation

/// A saved sign-in for a site.
struct SavedLogin: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    /// The host it was saved on, without `www.`.
    var site: String
    var username: String
    var password: String
    var created = Date()
    var lastUsed: Date?
}

/// A passkey Brauser made for a site. Brauser is the authenticator: the private key
/// lives in the vault, and nothing leaves this Mac.
struct SavedPasskey: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var credentialID: Data
    var rpID: String
    var userHandle: Data
    var userName: String
    var displayName: String
    /// P-256 private key, raw representation.
    var privateKey: Data
    var created = Date()
    var lastUsed: Date?

    var label: String { userName.isEmpty ? displayName : userName }
}

/// What to ask after someone signs in.
enum SaveOffer: Equatable, Sendable {
    case save(site: String, username: String, password: String)
    case update(id: UUID, site: String, username: String, password: String)

    var site: String {
        switch self { case .save(let site, _, _), .update(_, let site, _, _): site }
    }
    var username: String {
        switch self { case .save(_, let username, _), .update(_, _, let username, _): username }
    }
}

/// Brauser's own password manager: logins and passkeys, encrypted on disk with a key
/// that only this Mac's Secure Enclave can unwrap. Filling a password or using a passkey
/// asks for Touch ID or the Mac's password first.
@Observable
final class PasswordVault {
    static let shared = PasswordVault()

    private(set) var logins: [SavedLogin] = []
    private(set) var passkeys: [SavedPasskey] = []
    /// Sites where the person said "Never" to saving.
    private(set) var neverSave: [String] = []
    /// Set when the vault exists but couldn't be opened.
    private(set) var problem: String?

    @ObservationIgnored private let storage: VaultStorage?
    @ObservationIgnored private var key: SymmetricKey?
    @ObservationIgnored private var verifiedUntil: Date?

    /// How long one Touch ID check covers filling passwords.
    static let fillGrace: TimeInterval = 5 * 60

    init(storage: VaultStorage? = VaultStorage.standard) {
        self.storage = storage
        load()
    }

    var isEmpty: Bool { logins.isEmpty && passkeys.isEmpty }

    // MARK: Finding

    /// Logins to offer on `host`: ones saved on this exact host first, then the rest of the site,
    /// most recently used first.
    func logins(for host: String) -> [SavedLogin] {
        let host = SiteDomain.normalized(host)
        return logins
            .filter { SiteDomain.sameSite($0.site, host) }
            .sorted { a, b in
                let aExact = a.site == host, bExact = b.site == host
                if aExact != bExact { return aExact }
                return (a.lastUsed ?? a.created) > (b.lastUsed ?? b.created)
            }
    }

    func passkeys(for rpID: String, allowed: [Data] = []) -> [SavedPasskey] {
        passkeys
            .filter { $0.rpID == rpID && (allowed.isEmpty || allowed.contains($0.credentialID)) }
            .sorted { ($0.lastUsed ?? $0.created) > ($1.lastUsed ?? $1.created) }
    }

    // MARK: Saving

    /// Whether to offer saving what was just typed into a sign-in form.
    func offer(site: String, username: String, password: String) -> SaveOffer? {
        let site = SiteDomain.normalized(site)
        guard !password.isEmpty, !neverSave.contains(SiteDomain.registrable(site)) else { return nil }
        let candidates = logins(for: site)
        if !username.isEmpty {
            if let same = candidates.first(where: { $0.username.caseInsensitiveCompare(username) == .orderedSame }) {
                return same.password == password ? nil : .update(id: same.id, site: same.site, username: same.username, password: password)
            }
            return .save(site: site, username: username, password: password)
        }
        // No username on the form (a password-only step): known password, nothing to do;
        // one saved login for the site, it's probably a new password for it.
        if candidates.contains(where: { $0.password == password }) { return nil }
        if candidates.count == 1, let only = candidates.first {
            return .update(id: only.id, site: only.site, username: only.username, password: password)
        }
        return .save(site: site, username: "", password: password)
    }

    func accept(_ offer: SaveOffer) {
        switch offer {
        case .save(let site, let username, let password):
            logins.append(SavedLogin(site: site, username: username, password: password, lastUsed: .now))
        case .update(let id, _, _, let password):
            guard let index = logins.firstIndex(where: { $0.id == id }) else { return }
            logins[index].password = password
            logins[index].lastUsed = .now
        }
        persist()
    }

    func never(for site: String) {
        let domain = SiteDomain.registrable(site)
        guard !neverSave.contains(domain) else { return }
        neverSave.append(domain)
        persist()
    }

    func allowSaving(for domain: String) {
        neverSave.removeAll { $0 == domain }
        persist()
    }

    func markUsed(_ login: SavedLogin) {
        guard let index = logins.firstIndex(where: { $0.id == login.id }) else { return }
        logins[index].lastUsed = .now
        persist()
    }

    func delete(_ login: SavedLogin) {
        logins.removeAll { $0.id == login.id }
        persist()
    }

    func add(_ passkey: SavedPasskey) {
        // A site registering the same account again replaces the old passkey.
        passkeys.removeAll { $0.rpID == passkey.rpID && $0.userHandle == passkey.userHandle }
        passkeys.append(passkey)
        persist()
    }

    func markUsed(_ passkey: SavedPasskey) {
        guard let index = passkeys.firstIndex(where: { $0.id == passkey.id }) else { return }
        passkeys[index].lastUsed = .now
        persist()
    }

    func delete(_ passkey: SavedPasskey) {
        passkeys.removeAll { $0.id == passkey.id }
        persist()
    }

    // MARK: Importing

    /// Adds logins from a CSV export (Chrome, Safari and Apple Passwords, 1Password, Bitwarden,
    /// Firefox, Edge). Returns how many were added or updated.
    @discardableResult
    func importCSV(_ text: String) throws -> Int {
        let entries = try PasswordCSV.logins(from: text)
        var changed = 0
        for entry in entries {
            if let index = logins.firstIndex(where: { $0.site == entry.site && $0.username == entry.username }) {
                if logins[index].password != entry.password {
                    logins[index].password = entry.password
                    changed += 1
                }
            } else {
                logins.append(entry)
                changed += 1
            }
        }
        if changed > 0 { persist() }
        return changed
    }

    // MARK: Checking it's you

    /// Touch ID (or the Mac's password) before a password is filled, shown or copied.
    /// One check covers the next few minutes, as in Safari.
    func verify(_ reason: String) async -> Bool {
        if let verifiedUntil, verifiedUntil > .now { return true }
        guard await Self.askOwner(reason) else { return false }
        verifiedUntil = .now.addingTimeInterval(Self.fillGrace)
        return true
    }

    /// Touch ID every time, for passkeys: the site is told the person was verified.
    func verifyNow(_ reason: String) async -> Bool {
        guard await Self.askOwner(reason) else { return false }
        verifiedUntil = .now.addingTimeInterval(Self.fillGrace)
        return true
    }

    func lock() { verifiedUntil = nil }

    private static func askOwner(_ reason: String) async -> Bool {
        #if DEBUG
        // `-skipPasswordCheck YES` skips Touch ID in debug builds, for automated testing.
        if UserDefaults.standard.bool(forKey: "skipPasswordCheck") { return true }
        #endif
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }

    // MARK: Disk

    private struct Contents: Codable {
        var logins: [SavedLogin] = []
        var passkeys: [SavedPasskey] = []
        var neverSave: [String] = []
    }

    private func load() {
        guard let storage else { return }
        do {
            guard let sealed = try storage.readVault() else { return }
            let key = try storage.key()
            self.key = key
            let data = try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key)
            let contents = try JSONDecoder().decode(Contents.self, from: data)
            logins = contents.logins
            passkeys = contents.passkeys
            neverSave = contents.neverSave
        } catch {
            problem = "Brauser couldn't open its saved passwords (\(error.localizedDescription))."
        }
    }

    private func persist() {
        // Never overwrite a vault that couldn't be opened.
        guard let storage, problem == nil else { return }
        do {
            let key = try self.key ?? storage.key()
            self.key = key
            let data = try JSONEncoder().encode(Contents(logins: logins, passkeys: passkeys, neverSave: neverSave))
            guard let sealed = try AES.GCM.seal(data, using: key).combined else { return }
            try storage.writeVault(sealed)
        } catch {
            problem = "Brauser couldn't save your passwords (\(error.localizedDescription))."
        }
    }
}

/// Where the vault lives: an encrypted file, and the key to it, wrapped by the Secure Enclave.
///
/// The key file holds a Secure Enclave key (usable only on this device's Secure Enclave) and a
/// public key; the vault key is derived from the two by key agreement, so copying both files
/// to another machine opens nothing.
struct VaultStorage: Sendable {
    let folder: URL
    /// Tests pass a fixed key instead of using the Secure Enclave.
    var fixedKey: SymmetricKey?

    static var standard: VaultStorage? {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return VaultStorage(folder: support.appending(path: "Brauser/Passwords", directoryHint: .isDirectory))
    }

    private var vaultURL: URL { folder.appending(path: "vault") }
    private var keyURL: URL { folder.appending(path: "vault-key") }

    func readVault() throws -> Data? {
        FileManager.default.fileExists(atPath: vaultURL.path) ? try Data(contentsOf: vaultURL) : nil
    }

    func writeVault(_ data: Data) throws {
        try prepareFolder()
        try data.write(to: vaultURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: vaultURL.path)
    }

    private struct WrappedKey: Codable {
        var enclaveKey: Data
        var publicKey: Data
    }

    enum Failure: LocalizedError {
        case noSecureEnclave
        var errorDescription: String? { "this device has no Secure Enclave" }
    }

    func key() throws -> SymmetricKey {
        if let fixedKey { return fixedKey }
        #if targetEnvironment(simulator)
        // The iOS Simulator has no Secure Enclave. A random key in a file stands in for it
        // there, so saving and filling can be tried; it protects nothing.
        if !SecureEnclave.isAvailable {
            let url = folder.appending(path: "vault-simulator-key")
            if let data = try? Data(contentsOf: url), data.count == 32 { return SymmetricKey(data: data) }
            let key = SymmetricKey(size: .bits256)
            try prepareFolder()
            try key.withUnsafeBytes { Data($0) }.write(to: url, options: .atomic)
            return key
        }
        #endif
        if let data = try? Data(contentsOf: keyURL) {
            let wrapped = try JSONDecoder().decode(WrappedKey.self, from: data)
            let enclaveKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: wrapped.enclaveKey)
            let publicKey = try P256.KeyAgreement.PublicKey(x963Representation: wrapped.publicKey)
            return try Self.derive(enclaveKey, publicKey)
        }
        guard SecureEnclave.isAvailable else { throw Failure.noSecureEnclave }
        let enclaveKey = try SecureEnclave.P256.KeyAgreement.PrivateKey()
        let other = P256.KeyAgreement.PrivateKey()
        let wrapped = WrappedKey(enclaveKey: enclaveKey.dataRepresentation, publicKey: other.publicKey.x963Representation)
        try prepareFolder()
        try JSONEncoder().encode(wrapped).write(to: keyURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
        return try Self.derive(enclaveKey, other.publicKey)
    }

    private static func derive(_ enclaveKey: SecureEnclave.P256.KeyAgreement.PrivateKey, _ publicKey: P256.KeyAgreement.PublicKey) throws -> SymmetricKey {
        try enclaveKey.sharedSecretFromKeyAgreement(with: publicKey)
            .hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("Brauser vault".utf8), sharedInfo: Data(), outputByteCount: 32)
    }

    private func prepareFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}

/// Reads password exports. Columns are found by name, so the common formats all work.
enum PasswordCSV {
    enum Failure: LocalizedError {
        case noColumns
        var errorDescription: String? {
            "That file doesn't look like a password export. It needs a header row with website, username and password columns."
        }
    }

    static let urlColumns = ["url", "login_uri", "website", "web site", "login url", "site", "hostname", "origin"]
    static let usernameColumns = ["username", "login_username", "user name", "login", "email", "user", "login name"]
    static let passwordColumns = ["password", "login_password"]

    static func logins(from text: String) throws -> [SavedLogin] {
        let rows = parse(text)
        guard let header = rows.first?.map({ $0.lowercased().trimmingCharacters(in: .whitespaces) }) else { throw Failure.noColumns }
        func column(_ names: [String]) -> Int? {
            for name in names { if let index = header.firstIndex(of: name) { return index } }
            return nil
        }
        guard let url = column(urlColumns), let password = column(passwordColumns) else { throw Failure.noColumns }
        let username = column(usernameColumns)
        return rows.dropFirst().compactMap { row in
            func raw(_ index: Int?) -> String {
                guard let index, row.indices.contains(index) else { return "" }
                return row[index]
            }
            func value(_ index: Int?) -> String { raw(index).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let site = host(from: value(url)), !raw(password).isEmpty else { return nil }
            return SavedLogin(site: site, username: value(username), password: raw(password))
        }
    }

    /// `https://accounts.example.com/login` or a bare `example.com` → `accounts.example.com`.
    static func host(from text: String) -> String? {
        guard !text.isEmpty else { return nil }
        let withScheme = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: withScheme), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = url.host(), !host.isEmpty
        else { return nil }
        return SiteDomain.normalized(host)
    }

    /// RFC 4180: commas, quoted fields with doubled quotes, line breaks inside quotes.
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var iterator = text.makeIterator()
        var pending: Character? = nil
        func next() -> Character? {
            if let pending_ = pending { pending = nil; return pending_ }
            return iterator.next()
        }
        while let c = next() {
            if quoted {
                if c == "\"" {
                    if let following = next() {
                        if following == "\"" { field.append("\"") } else { quoted = false; pending = following }
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(c)
                }
                continue
            }
            switch c {
            case "\"" where field.isEmpty: quoted = true
            case ",": row.append(field); field = ""
            case "\n", "\r\n", "\r":
                row.append(field); field = ""
                if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                row = []
            default: field.append(c)
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }
}

/// Strong passwords in Safari's style: three groups of six, easy to read, hard to guess.
enum PasswordGenerator {
    static func make() -> String {
        let lower = Array("abcdefghijkmnopqrstuvwxyz"), upper = Array("ABCDEFGHJKLMNPQRSTUVWXYZ"), digits = Array("23456789")
        var characters = (0..<18).map { _ in lower.randomElement()! }
        var positions = Array(0..<18).shuffled()
        characters[positions.removeFirst()] = upper.randomElement()!
        characters[positions.removeFirst()] = digits.randomElement()!
        return stride(from: 0, to: 18, by: 6).map { String(characters[$0..<$0 + 6]) }.joined(separator: "-")
    }
}
