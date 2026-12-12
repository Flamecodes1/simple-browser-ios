import CommonCrypto
import CryptoKit
import Foundation

/// Simple Sync keys and encryption, protocol v1. Byte-identical with the PC
/// (`src-tauri/src/sync/crypto.rs`); `testvectors.json` pins both down.
enum SyncCrypto {
    static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    static let keyLength = 25
    static let salt = "simple-sync/v1"
    static let iterations: UInt32 = 600_000
    static let pad = 256

    static func generatePassphrase() -> String {
        var bytes = [UInt8](repeating: 0, count: keyLength)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return String(bytes.map { alphabet[Int($0 & 31)] })
    }

    /// `ABCDE…` -> `ABCDE-FGHJK-…`
    static func format(_ p: String) -> String {
        stride(from: 0, to: p.count, by: 5).map { i -> String in
            let s = p.index(p.startIndex, offsetBy: i)
            let e = p.index(s, offsetBy: min(5, p.count - i))
            return String(p[s..<e])
        }.joined(separator: "-")
    }

    /// Upper case, O->0, I/L->1, spaces and dashes dropped; also takes a
    /// `simplebrowser://sync?k=…` link. `nil` if it is not a valid key.
    static func normalize(_ input: String) -> String? {
        var raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.lowercased().hasPrefix("simplebrowser:"), let r = raw.range(of: "k=") {
            raw = String(raw[r.upperBound...])
        }
        var out = ""
        for c in raw.uppercased() {
            if c.isWhitespace || c == "-" || c == "_" { continue }
            switch c {
            case "O": out.append("0")
            case "I", "L": out.append("1")
            default: out.append(c)
            }
        }
        guard out.count == keyLength, out.allSatisfy({ alphabet.contains($0) }) else { return nil }
        return out
    }

    /// PBKDF2-HMAC-SHA256, 600 000 rounds (the slow step; run once, keep the seed).
    static func seed(passphrase: String) -> Data {
        var out = [UInt8](repeating: 0, count: 32)
        let pw = Array(passphrase.utf8)
        let saltBytes = Array(salt.utf8)
        _ = pw.withUnsafeBufferPointer { p in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                 UnsafeRawPointer(p.baseAddress!).assumingMemoryBound(to: Int8.self), pw.count,
                                 saltBytes, saltBytes.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iterations,
                                 &out, out.count)
        }
        return Data(out)
    }
}

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }

    init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            guard let b = UInt8(hex[i..<j], radix: 16) else { return nil }
            bytes.append(b)
            i = j
        }
        self.init(bytes)
    }
}

/// Everything derived from the passphrase.
struct SyncKeys {
    var space: String
    var token: String
    let enc: SymmetricKey
    let idKey: SymmetricKey

    init(seed: Data) {
        let ikm = SymmetricKey(data: seed)
        func derive(_ info: String, _ n: Int) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, info: Data(info.utf8), outputByteCount: n)
        }
        space = derive("simple-sync space", 16).bytes.hex
        token = derive("simple-sync token", 32).bytes.hex
        enc = derive("simple-sync enc", 32)
        idKey = derive("simple-sync id", 32)
    }

    func itemId(kind: String, key: String) -> String {
        var msg = Data(kind.utf8)
        msg.append(0)
        msg.append(Data(key.utf8))
        return Data(HMAC<SHA256>.authenticationCode(for: msg, using: idKey)).hex
    }

    private func aad(_ itemId: String) -> Data { Data("\(space)/\(itemId)".utf8) }

    /// Pads with spaces to a multiple of 256 and encrypts: nonce(12) || ciphertext || tag(16).
    func seal(itemId: String, plaintext: Data, nonce: Data? = nil) throws -> Data {
        var padded = plaintext
        let target = max(1, (plaintext.count + SyncCrypto.pad - 1) / SyncCrypto.pad) * SyncCrypto.pad
        padded.append(Data(repeating: 0x20, count: target - plaintext.count))
        let n = try nonce.map { try AES.GCM.Nonce(data: $0) } ?? AES.GCM.Nonce()
        let box = try AES.GCM.seal(padded, using: enc, nonce: n, authenticating: aad(itemId))
        guard let combined = box.combined else { throw CryptoKitError.incorrectParameterSize }
        return combined
    }

    func open(itemId: String, blob: Data) -> Data? {
        guard blob.count >= 28, let box = try? AES.GCM.SealedBox(combined: blob) else { return nil }
        return try? AES.GCM.open(box, using: enc, authenticating: aad(itemId))
    }
}

extension SymmetricKey {
    var bytes: Data { withUnsafeBytes { Data($0) } }
}
