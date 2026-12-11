import CryptoKit
import Foundation
import Security
import Testing
@testable import FridayChat

struct SealedTests {
    let audience = URL(string: "https://gateway.test")!
    let digest = "sha256:" + String(repeating: "c", count: 64)
    let nonce = SealedCloud.base64URL([UInt8](repeating: 1, count: 32))
    let leaf = SealedCloud.base64URL([UInt8](repeating: 2, count: 32))
    let boxKey = Data([3, 4, 5])
    let signer: SecKey
    let keys: [[String: Any]]

    init() throws {
        signer = try #require(SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil))
        let publicKey = try #require(SecKeyCopyPublicKey(signer))
        let pkcs1 = try #require(SecKeyCopyExternalRepresentation(publicKey, nil) as Data?)
        let parts = try #require(SealedCloud.elements(ArraySlice([UInt8](pkcs1)))?.first.flatMap { SealedCloud.elements($0.body) })
        keys = [["kty": "RSA", "kid": "k1", "n": SealedCloud.base64URL(parts[0].body), "e": SealedCloud.base64URL(parts[1].body)]]
    }

    func token(_ claims: [String: Any] = [:]) throws -> String {
        var payload: [String: Any] = [
            "iss": SealedCloud.issuer, "aud": audience.absoluteString, "exp": Date().timeIntervalSince1970 + 600,
            "swname": "CONFIDENTIAL_SPACE", "dbgstat": "disabled-since-boot",
            "submods": ["container": ["image_digest": digest]],
            "eat_nonce": [nonce, leaf, SealedCloud.base64URL(SHA256.hash(data: boxKey))],
        ]
        payload.merge(claims) { $1 }
        let head = SealedCloud.base64URL(try JSONSerialization.data(withJSONObject: ["alg": "RS256", "kid": "k1"]))
        let body = SealedCloud.base64URL(try JSONSerialization.data(withJSONObject: payload))
        let signature = try #require(SecKeyCreateSignature(signer, .rsaSignatureMessagePKCS1v15SHA256, Data("\(head).\(body)".utf8) as CFData, nil) as Data?)
        return "\(head).\(body).\(SealedCloud.base64URL(signature))"
    }

    func check(_ token: String, nonce: String? = nil, leaf: String? = nil, digests: Set<String>? = nil) throws -> String {
        try SealedCloud.verify(token, nonce: nonce ?? self.nonce, leaf: leaf ?? self.leaf, publicKey: boxKey, audience: audience,
                               digests: digests ?? [digest], keys: keys)
    }

    @Test func acceptsAReleasedBuildThatBindsTheNonceTLSKeyAndBoxKey() throws {
        #expect(try check(try token()) == digest)
    }

    @Test func refusesAnUnreleasedBuild() throws {
        #expect(throws: ChatError.self) { try check(try token(), digests: ["sha256:" + String(repeating: "d", count: 64)]) }
    }

    @Test func trustsTheCommittedSignedListsOnlyAsSignedAndForTheirOwnServer() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/FridayChat/Released")
        for name in ["gateway", "context"] {
            let text = try Data(contentsOf: folder.appendingPathComponent("\(name).txt"))
            let signature = try Data(contentsOf: folder.appendingPathComponent("\(name).txt.sig"))
            #expect(SealedService.signed(text, signature: signature, name: name) == SealedService.released(name))
            #expect(SealedService.signed(text + Data("\(digest)\n".utf8), signature: signature, name: name) == nil)
            #expect(SealedService.signed(text, signature: signature, name: name == "gateway" ? "context" : "gateway") == nil)
        }
    }

    @Test func embedsTheReleaseKeyThatSignsWindowsAndLinuxUpdates() throws {
        let pem = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../rust/installer/release-key.pub.pem")
        #expect(try String(contentsOf: pem, encoding: .utf8).contains(SealedService.releaseKey))
    }

    @Test func refusesAnotherNonceOrTLSKey() throws {
        let other = SealedCloud.base64URL([UInt8](repeating: 9, count: 32))
        #expect(throws: ChatError.self) { try check(try token(), nonce: other) }
        #expect(throws: ChatError.self) { try check(try token(), leaf: other) }
    }

    @Test func refusesDebuggableBoxesOtherAudiencesAndForgedSignatures() throws {
        #expect(throws: ChatError.self) { try check(try token(["dbgstat": "enabled"])) }
        #expect(throws: ChatError.self) { try check(try token(["aud": "https://elsewhere.test"])) }
        let parts = try token().split(separator: ".").map(String.init)
        let forged = SealedCloud.base64URL(try JSONSerialization.data(withJSONObject: ["iss": SealedCloud.issuer]))
        #expect(throws: ChatError.self) { try check("\(parts[0]).\(forged).\(parts[2])") }
    }
}
