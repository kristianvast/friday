import CryptoKit
import Foundation
import Security

public struct SealedService: Sendable {
    // rust/installer/release-key.pub.pem, the Ed25519 key that signs Windows/Linux updates and the lists at /sealed/.
    static let releaseKey = "MCowBQYDK2VwAyEAWbvfh9cNU8EUDhNPv1S+C7MvyaSk8G3QqanrvkNKJv0="
    public let base: URL
    public let digests: Set<String>
    public let list: URL?

    public init(base: URL, digests: Set<String>, list: URL? = nil) {
        self.base = base
        self.digests = digests
        self.list = list
    }

    public static func released(_ name: String) -> Set<String> {
        guard let url = Bundle.module.url(forResource: name, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return parse(text)
    }

    /// The released list `server/deploy-box.sh` signs and `scripts/release.sh` publishes, so a new box needs no app update.
    public static func list(_ name: String) -> URL? { URL(string: "https://friday.vastveit.dev/sealed/\(name).txt") }

    static func parse(_ text: String) -> Set<String> {
        Set(text.split(whereSeparator: \.isNewline).map(String.init).filter { $0.hasPrefix("sha256:") && $0.count == 71 })
    }

    static func signed(_ text: Data, signature: Data, name: String) -> Set<String>? {
        guard let spki = Data(base64Encoded: releaseKey), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: spki.suffix(32)),
              let raw = Data(base64Encoded: String(decoding: signature, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)),
              key.isValidSignature(raw, for: Data("friday-released:\(name)\n".utf8) + text) else { return nil }
        return parse(String(decoding: text, as: UTF8.self))
    }

    func signedDigests() async -> Set<String> {
        guard let list else { return [] }
        func load(_ url: URL) async throws -> Data {
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ChatError("No signed list at \(url)") }
            return data
        }
        do {
            let (text, signature) = try await (load(list), load(list.appendingPathExtension("sig")))
            return Self.signed(text, signature: signature, name: list.deletingPathExtension().lastPathComponent) ?? []
        } catch {
            return []
        }
    }
}

public struct Attested: Sendable {
    public let digest: String
    public let publicKey: Data?
    public let leaf: String?
}

public final class SealedCloud: NSObject, URLSessionDelegate, @unchecked Sendable {
    public static let issuer = "https://confidentialcomputing.googleapis.com"
    /// Posted with the host as object when a server runs a build neither the bundled nor the signed list knows: this app is too old.
    public static let untrusted = Notification.Name("FridaySealedServerUntrusted")
    static let unreleased = "Sealed server attestation rejected: image digest is not a released build"
    private let services: [SealedService]
    private let jwks: URL?
    private let lock = NSLock()
    private var verified: [String: String] = [:]
    private var refused: Set<String> = []
    private var pending: [String: Task<Attested, Error>] = [:]
    public private(set) lazy var session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)

    public init(services: [SealedService], jwks: URL? = nil) {
        self.services = services
        self.jwks = jwks
    }

    public func attest(_ base: URL) async throws -> Attested {
        guard let service = services.first(where: { $0.base.host == base.host && $0.base.scheme == base.scheme }) else {
            throw ChatError("\(base.host ?? "This server") is not a sealed Friday server")
        }
        let attested = try await attested(service)
        if let host = base.host, let leaf = attested.leaf { lock.withLock { verified[host] = leaf } }
        return attested
    }

    public func refused(_ host: String) -> Bool { lock.withLock { refused.contains(host) } }

    private func attested(_ service: SealedService) async throws -> Attested {
        let host = service.base.host ?? ""
        do {
            let attested = try await Self.fetch(service, jwks: jwks)
            lock.withLock { _ = refused.remove(host) }
            return attested
        } catch let error as ChatError where error.message == Self.unreleased {
            if lock.withLock({ refused.insert(host).inserted }) { NotificationCenter.default.post(name: Self.untrusted, object: host) }
            throw error
        }
    }

    public func wrap(_ secret: Data, for attested: Attested) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let spki = attested.publicKey, let pkcs1 = Self.rsaKey(fromSPKI: spki), let key = Self.rsaPublicKey(pkcs1),
              let wrapped = SecKeyCreateEncryptedData(key, .rsaEncryptionOAEPSHA256, secret as CFData, &error) as Data? else {
            throw ChatError("Could not wrap the key for the sealed server")
        }
        return wrapped
    }

    public func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                           completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = space.serverTrust,
              let service = services.first(where: { $0.base.scheme == "https" && $0.base.host == space.host }) else {
            return completionHandler(.performDefaultHandling, nil)
        }
        guard SecTrustEvaluateWithError(trust, nil), let certificate = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              let leaf = Self.spkiHash(certificate) else { return completionHandler(.cancelAuthenticationChallenge, nil) }
        let accept = { completionHandler(.useCredential, URLCredential(trust: trust)) }
        if lock.withLock({ verified[space.host] == leaf }) { return accept() }
        let task = lock.withLock { () -> Task<Attested, Error> in
            if let running = pending[space.host] { return running }
            let started = Task { try await self.attested(service) }
            pending[space.host] = started
            return started
        }
        Task {
            let attested = try? await task.value
            let matched = lock.withLock { () -> Bool in
                pending[space.host] = nil
                guard let seen = attested?.leaf else { return false }
                verified[space.host] = seen
                return seen == leaf
            }
            if matched { accept() } else { completionHandler(.cancelAuthenticationChallenge, nil) }
        }
    }

    private static func fetch(_ service: SealedService, jwks: URL?) async throws -> Attested {
        let nonce = base64URL(try random(32))
        let watch = LeafWatch()
        let session = URLSession(configuration: .ephemeral, delegate: watch, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let root = service.base.absoluteString.hasSuffix("/") ? service.base.absoluteString : service.base.absoluteString + "/"
        guard let url = URL(string: root + "v1/attest?nonce=" + nonce) else { throw ChatError("Invalid sealed server address") }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let reply = try JSONSerialization.jsonObject(with: data) as? [String: Any], let token = reply["token"] as? String else {
            throw ChatError("\(service.base.host ?? "The server") did not prove it is a sealed Friday server")
        }
        let leaf = watch.leaf
        if service.base.scheme == "https", leaf == nil { throw ChatError("The sealed server's TLS certificate was not seen") }
        let publicKey = (reply["publicKey"] as? String).flatMap(pemBody)
        let keys = try await attestationKeys(jwks)
        func check(_ digests: Set<String>) throws -> String {
            try verify(token, nonce: nonce, leaf: leaf, publicKey: publicKey, audience: service.base, digests: digests, keys: keys)
        }
        let digest: String
        do {
            digest = try check(service.digests)
        } catch let error as ChatError where error.message == unreleased && service.list != nil {
            digest = try check(service.digests.union(await service.signedDigests()))
        }
        return Attested(digest: digest, publicKey: publicKey, leaf: leaf)
    }

    static func verify(_ token: String, nonce: String, leaf: String?, publicKey: Data?, audience: URL, digests: Set<String>,
                       keys: [[String: Any]], now: Date = Date()) throws -> String {
        func reject(_ reason: String) -> ChatError { ChatError("Sealed server attestation rejected: \(reason)") }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let header = jwtPart(parts[0]), let claims = jwtPart(parts[1]),
              let signature = base64URLDecode(parts[2]), header["alg"] as? String == "RS256" else { throw reject("malformed token") }
        let kid = header["kid"] as? String
        let signed = Data("\(parts[0]).\(parts[1])".utf8)
        guard keys.contains(where: { jwk in
            guard jwk["kty"] as? String == "RSA", kid == nil || jwk["kid"] as? String == kid,
                  let n = (jwk["n"] as? String).flatMap(base64URLDecode), let e = (jwk["e"] as? String).flatMap(base64URLDecode),
                  let key = rsaPublicKey(der(0x30, integer(n) + integer(e))) else { return false }
            return SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, signed as CFData, signature as CFData, nil)
        }) else { throw reject("signature does not match the attestation keys") }
        let time = now.timeIntervalSince1970
        guard let expires = claims["exp"] as? Double, expires > time else { throw reject("token expired") }
        if let notBefore = claims["nbf"] as? Double, notBefore > time + 60 { throw reject("token not yet valid") }
        guard claims["iss"] as? String == issuer else { throw reject("wrong issuer") }
        func trimmed(_ text: String) -> String { text.hasSuffix("/") ? String(text.dropLast()) : text }
        let base = trimmed(audience.absoluteString)
        let audiences = claims["aud"] as? [String] ?? [claims["aud"] as? String].compactMap { $0 }
        guard audiences.contains(where: { trimmed($0) == base }) else { throw reject("wrong audience") }
        guard claims["swname"] as? String == "CONFIDENTIAL_SPACE" else { throw reject("not Confidential Space") }
        guard claims["dbgstat"] as? String == "disabled-since-boot" else { throw reject("debugging is enabled") }
        guard let digest = ((claims["submods"] as? [String: Any])?["container"] as? [String: Any])?["image_digest"] as? String,
              digests.contains(digest) else { throw ChatError(unreleased) }
        let nonces = claims["eat_nonce"] as? [String] ?? [claims["eat_nonce"] as? String].compactMap { $0 }
        let expected = [nonce, leaf ?? base64URL(SHA256.hash(data: Data()))] + (publicKey.map { [base64URL(SHA256.hash(data: $0))] } ?? [])
        guard nonces == expected else { throw reject("nonce does not match") }
        return digest
    }

    private static func attestationKeys(_ override: URL?) async throws -> [[String: Any]] {
        var source = override
        if source == nil, let discovery = URL(string: issuer + "/.well-known/openid-configuration") {
            source = (try await fetchJSON(discovery)["jwks_uri"] as? String).flatMap(URL.init(string:))
        }
        guard let source else { throw ChatError("Attestation keys are unavailable") }
        return try await fetchJSON(source)["keys"] as? [[String: Any]] ?? []
    }

    private static func fetchJSON(_ url: URL) async throws -> [String: Any] {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ChatError("Could not read \(url.host ?? "the attestation keys")")
        }
        return json
    }

    static func spkiHash(_ certificate: SecCertificate) -> String? {
        let bytes = ArraySlice([UInt8](SecCertificateCopyData(certificate) as Data))
        guard let outer = elements(bytes)?.first, let tbs = elements(outer.body)?.first, let fields = elements(tbs.body) else { return nil }
        let offset = fields.first?.tag == 0xA0 ? 1 : 0
        guard fields.count > offset + 5 else { return nil }
        return base64URL(SHA256.hash(data: Data(fields[offset + 5].whole)))
    }

    static func rsaPublicKey(_ pkcs1: [UInt8]) -> SecKey? {
        SecKeyCreateWithData(Data(pkcs1) as CFData,
                             [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil)
    }

    static func der(_ tag: UInt8, _ body: [UInt8]) -> [UInt8] {
        guard body.count >= 0x80 else { return [tag, UInt8(body.count)] + body }
        let length = withUnsafeBytes(of: UInt32(body.count).bigEndian, Array.init).drop { $0 == 0 }
        return [tag, 0x80 | UInt8(length.count)] + length + body
    }

    static func integer(_ bytes: Data) -> [UInt8] {
        let value = Array(bytes.drop { $0 == 0 })
        return der(0x02, (value.first ?? 0x80) >= 0x80 ? [0] + value : value)
    }

    static func elements(_ bytes: ArraySlice<UInt8>) -> [(tag: UInt8, whole: ArraySlice<UInt8>, body: ArraySlice<UInt8>)]? {
        var result: [(tag: UInt8, whole: ArraySlice<UInt8>, body: ArraySlice<UInt8>)] = []
        var index = bytes.startIndex
        while index < bytes.endIndex {
            guard bytes.endIndex - index >= 2 else { return nil }
            var length = Int(bytes[index + 1]), header = 2
            if length >= 0x80 {
                let count = length - 0x80
                guard (1...4).contains(count), bytes.endIndex - index >= 2 + count else { return nil }
                length = bytes[(index + 2)..<(index + 2 + count)].reduce(0) { $0 << 8 | Int($1) }
                header += count
            }
            let end = index + header + length
            guard end <= bytes.endIndex else { return nil }
            result.append((bytes[index], bytes[index..<end], bytes[(index + header)..<end]))
            index = end
        }
        return result
    }

    static func rsaKey(fromSPKI spki: Data) -> [UInt8]? {
        guard let outer = elements(ArraySlice([UInt8](spki)))?.first, outer.tag == 0x30,
              let parts = elements(outer.body), parts.count == 2, parts[1].tag == 0x03 else { return nil }
        return Array(parts[1].body.dropFirst())
    }

    private static func pemBody(_ pem: String) -> Data? {
        Data(base64Encoded: pem.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("-----") }.joined())
    }

    private static func jwtPart(_ part: String) -> [String: Any]? {
        base64URLDecode(part).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    static func base64URL<Bytes: Sequence>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func base64URLDecode(_ text: String) -> Data? {
        var value = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        value += String(repeating: "=", count: (4 - value.count % 4) % 4)
        return Data(base64Encoded: value)
    }

    private static func random(_ count: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else { throw ChatError("No secure random bytes") }
        return bytes
    }
}

private final class LeafWatch: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: String?

    var leaf: String? { lock.withLock { seen } }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else { return completionHandler(.performDefaultHandling, nil) }
        guard SecTrustEvaluateWithError(trust, nil), let certificate = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              let hash = SealedCloud.spkiHash(certificate) else { return completionHandler(.cancelAuthenticationChallenge, nil) }
        lock.withLock { seen = hash }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}
