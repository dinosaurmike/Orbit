import CryptoKit
import Foundation

/// The cryptography for Orbit Desk, with Apple's CryptoKit. Must match desk/orbit_desk.py exactly.
nonisolated enum DeskCrypto {
    static func random(_ size: Int) -> Data { Data((0..<size).map { _ in UInt8.random(in: 0...255) }) }   // the system generator is cryptographically secure

    static func hkdf(_ key: Data, salt: Data?, info: Data, length: Int = 32) -> Data {
        // A missing salt means 32 zero bytes, as the standard says
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key), salt: salt ?? Data(count: 32), info: info, outputByteCount: length)
            .withUnsafeBytes { Data($0) }
    }

    static func hmac(_ key: Data, _ data: Data) -> Data { Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key))) }
    static func sha256(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }
    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    /// Everything swapped while pairing, each part after its length, so two different swaps never match.
    static func transcript(_ parts: Data...) -> Data {
        parts.reduce(into: Data()) { out, part in
            withUnsafeBytes(of: UInt32(part.count).bigEndian) { out.append(contentsOf: $0) }
            out.append(part)
        }
    }

    /// CryptoKit checks that the computer's key really is a point on the curve.
    static func sharedSecret(_ mine: P256.KeyAgreement.PrivateKey, _ theirs: Data) throws -> Data {
        try mine.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: theirs)).withUnsafeBytes { Data($0) }
    }

    static func seal(_ key: Data, _ plain: Data, aad: Data) throws -> Data {
        try AES.GCM.seal(plain, using: SymmetricKey(data: key), authenticating: aad).combined!
    }

    /// 12-byte IV, the encrypted bytes, 16-byte tag. Throws if anything was changed, or it answers another request.
    static func open(_ key: Data, _ sealed: Data, aad: Data) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: SymmetricKey(data: key), authenticating: aad)
    }

    static func same(_ a: Data, _ b: Data) -> Bool {
        a.count == b.count && zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
