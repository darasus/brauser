import CryptoKit
import Foundation

/// The authenticator side of WebAuthn, enough for passkeys: ES256 keys, "none" attestation.
/// Brauser builds the client data itself from the page's real origin, so a page can't
/// sign for another site.
enum WebAuthn {
    enum Failure: String, Error {
        case notAllowed = "NotAllowedError"
        case security = "SecurityError"
        case notSupported = "NotSupportedError"
        case invalidState = "InvalidStateError"
        case aborted = "AbortError"

        var message: String {
            switch self {
            case .notAllowed: "The operation either timed out or was not allowed."
            case .security: "The relying party ID is not valid for this page."
            case .notSupported: "Brauser passkeys use ES256, which this site doesn't accept."
            case .invalidState: "A passkey for this account is already saved in Brauser."
            case .aborted: "The operation was aborted."
            }
        }

        var reply: [String: Any] { ["error": rawValue, "message": message] }
    }

    /// COSE algorithm −7: ECDSA with P-256 and SHA-256.
    static let es256 = -7

    enum Flags {
        static let userPresent: UInt8 = 0x01
        static let userVerified: UInt8 = 0x04
        static let attestedData: UInt8 = 0x40
    }

    /// The page's origin, as WebAuthn writes it: `https://example.com` (port only if not default).
    static func origin(scheme: String, host: String, port: Int) -> String {
        let defaultPort = scheme == "https" ? 443 : scheme == "http" ? 80 : 0
        return port == 0 || port == defaultPort ? "\(scheme)://\(host)" : "\(scheme)://\(host):\(port)"
    }

    /// Passkeys need a secure page: HTTPS, or a page on this Mac.
    static func isSecure(scheme: String, host: String) -> Bool {
        scheme == "https" || (scheme == "http" && (host == "localhost" || host.hasSuffix(".localhost") || host == "127.0.0.1"))
    }

    /// `{"type":…,"challenge":…,"origin":…,"crossOrigin":false}`, in the order browsers use.
    static func clientDataJSON(type: String, challenge: String, origin: String) -> Data {
        func quoted(_ s: String) -> String {
            var out = "\""
            for scalar in s.unicodeScalars {
                switch scalar {
                case "\"": out += "\\\""
                case "\\": out += "\\\\"
                case _ where scalar.value < 0x20: out += String(format: "\\u%04x", scalar.value)
                default: out.unicodeScalars.append(scalar)
                }
            }
            return out + "\""
        }
        return Data("{\"type\":\(quoted(type)),\"challenge\":\(quoted(challenge)),\"origin\":\(quoted(origin)),\"crossOrigin\":false}".utf8)
    }

    /// Authenticator data: RP ID hash, flags, a zero sign count, and for a new passkey its
    /// credential ID and public key.
    static func authenticatorData(rpID: String, flags: UInt8, credentialID: Data? = nil, publicKey: P256.Signing.PublicKey? = nil) -> Data {
        var data = Data(SHA256.hash(data: Data(rpID.utf8)))
        var flags = flags
        if credentialID != nil { flags |= Flags.attestedData }
        data.append(flags)
        // Passkeys that sync or live in one place report 0 and never count up.
        data.append(contentsOf: [0, 0, 0, 0])
        if let credentialID, let publicKey {
            data.append(Data(count: 16)) // AAGUID: zeros with "none" attestation
            data.append(UInt8(credentialID.count >> 8))
            data.append(UInt8(credentialID.count & 0xFF))
            data.append(credentialID)
            data.append(coseKey(publicKey))
        }
        return data
    }

    /// The public key as a COSE_Key map: {1: 2 (EC2), 3: −7 (ES256), −1: 1 (P-256), −2: x, −3: y}.
    static func coseKey(_ key: P256.Signing.PublicKey) -> Data {
        let raw = key.rawRepresentation // x ‖ y, 32 bytes each
        var data = Data([0xA5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20])
        data.append(raw.prefix(32))
        data.append(contentsOf: [0x22, 0x58, 0x20])
        data.append(raw.suffix(32))
        return data
    }

    /// `{"fmt": "none", "attStmt": {}, "authData": …}` in CBOR, keys in canonical order.
    static func attestationObject(authData: Data) -> Data {
        var data = Data([0xA3])
        data.append(cborText("fmt")); data.append(cborText("none"))
        data.append(cborText("attStmt")); data.append(0xA0)
        data.append(cborText("authData")); data.append(cborBytesHeader(authData.count)); data.append(authData)
        return data
    }

    private static func cborText(_ s: String) -> Data {
        let bytes = Data(s.utf8)
        precondition(bytes.count < 24)
        return Data([0x60 | UInt8(bytes.count)]) + bytes
    }

    private static func cborBytesHeader(_ count: Int) -> Data {
        switch count {
        case ..<24: Data([0x40 | UInt8(count)])
        case ..<256: Data([0x58, UInt8(count)])
        default: Data([0x59, UInt8(count >> 8), UInt8(count & 0xFF)])
        }
    }

    /// The assertion signature: ECDSA over authenticator data ‖ SHA-256(client data), DER encoded.
    static func signature(_ key: P256.Signing.PrivateKey, authData: Data, clientData: Data) throws -> Data {
        try key.signature(for: authData + Data(SHA256.hash(data: clientData))).derRepresentation
    }

    // MARK: Base64url

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func data(base64url text: String) -> Data? {
        guard text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        return Data(base64Encoded: base64)
    }
}

/// A WebAuthn request from a page, read from what the page script sent.
struct PasskeyRequest: Sendable {
    enum Kind: Sendable { case create, get, conditionalGet }

    var kind: Kind
    var requestID: Int
    var origin: String
    var host: String
    var rpID: String
    var challenge: String
    // create
    var rpName = ""
    var userHandle = Data()
    var userName = ""
    var displayName = ""
    var algorithms: [Int] = []
    var excluded: [Data] = []
    var wantsCredProps = false
    // get
    var allowed: [Data] = []

    /// Reads the message. `scheme`, `host` and `port` come from WebKit's frame info, never the page.
    static func read(_ body: [String: Any], scheme: String, host: String, port: Int) -> Result<PasskeyRequest, WebAuthn.Failure> {
        let host = host.lowercased()
        guard WebAuthn.isSecure(scheme: scheme, host: host) else { return .failure(.security) }
        guard let type = body["type"] as? String, let challenge = body["challenge"] as? String,
              WebAuthn.data(base64url: challenge) != nil, !challenge.isEmpty
        else { return .failure(.notAllowed) }
        let requestID = (body["id"] as? NSNumber)?.intValue ?? 0
        let rpID = ((body["rpId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? host).lowercased()
        guard SiteDomain.isValidRPID(rpID, for: host) else { return .failure(.security) }
        let origin = WebAuthn.origin(scheme: scheme, host: host, port: port)
        func ids(_ key: String) -> [Data] { (body[key] as? [String] ?? []).compactMap { WebAuthn.data(base64url: $0) } }

        switch type {
        case "create":
            guard let user = body["userId"] as? String, let handle = WebAuthn.data(base64url: user), !handle.isEmpty, handle.count <= 64
            else { return .failure(.notAllowed) }
            var request = PasskeyRequest(kind: .create, requestID: requestID, origin: origin, host: host, rpID: rpID, challenge: challenge)
            request.rpName = body["rpName"] as? String ?? rpID
            request.userHandle = handle
            request.userName = body["userName"] as? String ?? ""
            request.displayName = body["displayName"] as? String ?? ""
            request.algorithms = (body["algs"] as? [NSNumber] ?? []).map(\.intValue)
            request.excluded = ids("exclude")
            request.wantsCredProps = body["credProps"] as? Bool ?? false
            return .success(request)
        case "get":
            var request = PasskeyRequest(kind: (body["conditional"] as? Bool ?? false) ? .conditionalGet : .get,
                                         requestID: requestID, origin: origin, host: host, rpID: rpID, challenge: challenge)
            request.allowed = ids("allow")
            return .success(request)
        default:
            return .failure(.notAllowed)
        }
    }

    // MARK: Answers

    /// Makes a new passkey for a `create` request. Returns it (to save) and the page's answer.
    func register() throws -> (SavedPasskey, [String: Any]) {
        guard algorithms.isEmpty || algorithms.contains(WebAuthn.es256) else { throw WebAuthn.Failure.notSupported }
        let key = P256.Signing.PrivateKey()
        var credentialID = Data(count: 16)
        _ = credentialID.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        let clientData = WebAuthn.clientDataJSON(type: "webauthn.create", challenge: challenge, origin: origin)
        let authData = WebAuthn.authenticatorData(rpID: rpID, flags: WebAuthn.Flags.userPresent | WebAuthn.Flags.userVerified,
                                                  credentialID: credentialID, publicKey: key.publicKey)
        let passkey = SavedPasskey(credentialID: credentialID, rpID: rpID, userHandle: userHandle,
                                   userName: userName, displayName: displayName, privateKey: key.rawRepresentation)
        var reply: [String: Any] = [
            "id": WebAuthn.base64url(credentialID),
            "clientDataJSON": WebAuthn.base64url(clientData),
            "attestationObject": WebAuthn.base64url(WebAuthn.attestationObject(authData: authData)),
            "authenticatorData": WebAuthn.base64url(authData),
            "publicKey": WebAuthn.base64url(key.publicKey.derRepresentation),
        ]
        if wantsCredProps { reply["extensions"] = ["credProps": ["rk": true]] }
        return (passkey, reply)
    }

    /// Signs in with `passkey` for a `get` request.
    func assert(with passkey: SavedPasskey) throws -> [String: Any] {
        let key = try P256.Signing.PrivateKey(rawRepresentation: passkey.privateKey)
        let clientData = WebAuthn.clientDataJSON(type: "webauthn.get", challenge: challenge, origin: origin)
        let authData = WebAuthn.authenticatorData(rpID: rpID, flags: WebAuthn.Flags.userPresent | WebAuthn.Flags.userVerified)
        return [
            "id": WebAuthn.base64url(passkey.credentialID),
            "clientDataJSON": WebAuthn.base64url(clientData),
            "authenticatorData": WebAuthn.base64url(authData),
            "signature": WebAuthn.base64url(try WebAuthn.signature(key, authData: authData, clientData: clientData)),
            "userHandle": WebAuthn.base64url(passkey.userHandle),
        ]
    }
}
