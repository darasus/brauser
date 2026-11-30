import CryptoKit
import Foundation
import Testing
@testable import Brauser

struct SiteDomainTests {
    @Test func sitesShareLoginsAcrossSubdomains() {
        #expect(SiteDomain.registrable("accounts.google.com") == "google.com")
        #expect(SiteDomain.registrable("www.Example.co.uk") == "example.co.uk")
        #expect(SiteDomain.sameSite("accounts.google.com", "mail.google.com"))
        #expect(!SiteDomain.sameSite("alice.github.io", "bob.github.io"))
        #expect(!SiteDomain.sameSite("example.com", "example.org"))
    }

    @Test func relyingPartyIDsMustBelongToThePage() {
        #expect(SiteDomain.isValidRPID("github.com", for: "github.com"))
        #expect(SiteDomain.isValidRPID("google.com", for: "accounts.google.com"))
        #expect(!SiteDomain.isValidRPID("evil.com", for: "github.com"))
        #expect(!SiteDomain.isValidRPID("com", for: "github.com"))
        #expect(!SiteDomain.isValidRPID("github.io", for: "alice.github.io"))
        #expect(!SiteDomain.isValidRPID("ub.com", for: "github.com"))
        #expect(SiteDomain.isValidRPID("localhost", for: "localhost"))
    }
}

struct VaultTests {
    func vault() -> PasswordVault {
        let folder = FileManager.default.temporaryDirectory.appending(path: "brauser-vault-\(UUID().uuidString)")
        return PasswordVault(storage: VaultStorage(folder: folder, fixedKey: SymmetricKey(size: .bits256)))
    }

    @Test func offersToSaveThenUpdate() throws {
        let vault = vault()
        let first = try #require(vault.offer(site: "www.github.com", username: "ann", password: "one"))
        #expect(first == .save(site: "github.com", username: "ann", password: "one"))
        vault.accept(first)
        #expect(vault.offer(site: "github.com", username: "ANN", password: "one") == nil)
        guard case .update(_, _, "ann", "two")? = vault.offer(site: "github.com", username: "ann", password: "two") else {
            Issue.record("expected an update")
            return
        }
        #expect(vault.logins(for: "gist.github.com").map(\.username) == ["ann"])
    }

    @Test func passwordOnlyStepUpdatesTheOneLogin() {
        let vault = vault()
        vault.accept(.save(site: "example.com", username: "ann", password: "old"))
        guard case .update(_, _, "ann", "new")? = vault.offer(site: "example.com", username: "", password: "new") else {
            Issue.record("expected an update")
            return
        }
        #expect(vault.offer(site: "example.com", username: "", password: "old") == nil)
    }

    @Test func neverSavingCoversTheWholeSite() {
        let vault = vault()
        vault.never(for: "login.example.com")
        #expect(vault.offer(site: "example.com", username: "ann", password: "x") == nil)
    }

    @Test func survivesReopening() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "brauser-vault-\(UUID().uuidString)")
        let key = SymmetricKey(size: .bits256)
        let vault = PasswordVault(storage: VaultStorage(folder: folder, fixedKey: key))
        vault.accept(.save(site: "example.com", username: "ann", password: "secret"))
        let raw = try Data(contentsOf: folder.appending(path: "vault"))
        #expect(raw.range(of: Data("secret".utf8)) == nil)
        let reopened = PasswordVault(storage: VaultStorage(folder: folder, fixedKey: key))
        #expect(reopened.logins.map(\.password) == ["secret"])
        let wrongKey = PasswordVault(storage: VaultStorage(folder: folder, fixedKey: SymmetricKey(size: .bits256)))
        #expect(wrongKey.logins.isEmpty && wrongKey.problem != nil)
    }

    @Test func importsCommonExports() throws {
        let chrome = "name,url,username,password,note\nGitHub,https://github.com/login,ann,\"p,a\"\"ss\",\n"
        let bitwarden = "folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password,login_totp\n,,login,Site,,,0,https://www.example.org/,bob,hunter2,\n"
        let apple = "Title,URL,Username,Password,Notes,OTPAuth\r\nShop,shop.example.co.uk,carol,pw3,,\r\n"
        let vault = vault()
        #expect(try vault.importCSV(chrome) == 1)
        #expect(try vault.importCSV(bitwarden) == 1)
        #expect(try vault.importCSV(apple) == 1)
        #expect(try vault.importCSV(chrome) == 0)
        #expect(vault.logins.first { $0.site == "github.com" }?.password == "p,a\"ss")
        #expect(vault.logins.first { $0.site == "example.org" }?.username == "bob")
        #expect(vault.logins.first { $0.site == "shop.example.co.uk" }?.password == "pw3")
        #expect(throws: PasswordCSV.Failure.self) { try vault.importCSV("a,b\n1,2\n") }
    }

    @Test func strongPasswordsLookLikeSafaris() {
        let password = PasswordGenerator.make()
        #expect(password.count == 20)
        #expect(password.split(separator: "-").count == 3)
        #expect(password.contains(where: \.isUppercase) && password.contains(where: \.isNumber))
    }
}

struct WebAuthnTests {
    let challenge = WebAuthn.base64url(Data("challenge-bytes-123".utf8))

    func request(_ body: [String: Any], host: String = "example.com") throws -> PasskeyRequest {
        try PasskeyRequest.read(body, scheme: "https", host: host, port: 0).get()
    }

    @Test func registersAndSignsInVerifiably() throws {
        let create = try request(["type": "create", "id": 1, "challenge": challenge, "userId": WebAuthn.base64url(Data([1, 2, 3])),
                                  "userName": "ann@example.com", "displayName": "Ann", "algs": [-8, -7]])
        let (passkey, reply) = try create.register()
        #expect(passkey.rpID == "example.com" && passkey.userHandle == Data([1, 2, 3]))

        // Client data carries the real origin and the page's challenge.
        let clientData = try #require(WebAuthn.data(base64url: reply["clientDataJSON"] as! String))
        let json = try JSONSerialization.jsonObject(with: clientData) as! [String: Any]
        #expect(json["type"] as? String == "webauthn.create")
        #expect(json["origin"] as? String == "https://example.com")
        #expect(json["challenge"] as? String == challenge)

        // Authenticator data: RP ID hash, UP+UV+AT flags, the credential, then the COSE key.
        let authData = try #require(WebAuthn.data(base64url: reply["authenticatorData"] as! String))
        #expect(authData.prefix(32) == Data(SHA256.hash(data: Data("example.com".utf8))))
        #expect(authData[32] == 0x45)
        #expect(authData[53] == 0 && authData[54] == 16)
        #expect(authData[55..<71] == passkey.credentialID)
        let publicKey = try P256.Signing.PrivateKey(rawRepresentation: passkey.privateKey).publicKey
        #expect(authData.suffix(from: 71) == WebAuthn.coseKey(publicKey))

        let attestation = try #require(WebAuthn.data(base64url: reply["attestationObject"] as! String))
        #expect(attestation.prefix(5) == Data([0xA3, 0x63, 0x66, 0x6D, 0x74])) // {"fmt"
        #expect(attestation.suffix(authData.count) == authData)

        // Signing in: the site checks the signature with the public key from registration.
        let get = try request(["type": "get", "id": 2, "challenge": challenge, "allow": [WebAuthn.base64url(passkey.credentialID)]],
                              host: "login.example.com")
        let assertion = try get.assert(with: passkey)
        let signedData = try #require(WebAuthn.data(base64url: assertion["authenticatorData"] as! String))
        let signedClient = try #require(WebAuthn.data(base64url: assertion["clientDataJSON"] as! String))
        let signature = try P256.Signing.ECDSASignature(derRepresentation: #require(WebAuthn.data(base64url: assertion["signature"] as! String)))
        #expect(publicKey.isValidSignature(signature, for: signedData + Data(SHA256.hash(data: signedClient))))
        #expect(signedData[32] == 0x05)
        #expect(String(data: signedClient, encoding: .utf8)!.contains("\"origin\":\"https://login.example.com\""))
        #expect(assertion["userHandle"] as? String == WebAuthn.base64url(Data([1, 2, 3])))
    }

    @Test func refusesOtherSitesAndInsecurePages() {
        let body: [String: Any] = ["type": "get", "challenge": challenge, "rpId": "bank.com"]
        guard case .failure(.security) = PasskeyRequest.read(body, scheme: "https", host: "evil.com", port: 0) else {
            Issue.record("expected a security error")
            return
        }
        guard case .failure(.security) = PasskeyRequest.read(["type": "get", "challenge": challenge], scheme: "http", host: "example.com", port: 0) else {
            Issue.record("expected a security error")
            return
        }
    }

    @Test func refusesAlgorithmsItCantDo() throws {
        let create = try request(["type": "create", "challenge": challenge, "userId": "AQ", "algs": [-257]])
        #expect(throws: WebAuthn.Failure.notSupported) { _ = try create.register() }
    }
}
