import XCTest
@testable import SimpleBrowser

/// The iPhone must compute exactly what the PC computes (`sync/testvectors.json`,
/// written by the Rust tests).
final class CryptoTests: XCTestCase {
    private func vectors() throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "testvectors", withExtension: "json"))
        return try XCTUnwrap(JSON.object(Data(contentsOf: url)))
    }

    func testMatchesPcTestVectors() throws {
        let v = try vectors()
        let passphrase = try XCTUnwrap(v["passphrase"] as? String)
        XCTAssertEqual(SyncCrypto.format(passphrase), v["formatted"] as? String)
        XCTAssertEqual(SyncCrypto.normalize(v["formatted"] as! String), passphrase)

        let seed = SyncCrypto.seed(passphrase: passphrase)
        XCTAssertEqual(seed.hex, v["seed"] as? String)
        let keys = SyncKeys(seed: seed)
        XCTAssertEqual(keys.space, v["space"] as? String)
        XCTAssertEqual(keys.token, v["token"] as? String)
        XCTAssertEqual(keys.enc.bytes.hex, v["enc"] as? String)
        XCTAssertEqual(keys.idKey.bytes.hex, v["id"] as? String)

        let item = try XCTUnwrap(v["item"] as? [String: Any])
        let id = keys.itemId(kind: item["kind"] as! String, key: item["key"] as! String)
        XCTAssertEqual(id, item["id"] as? String)

        let plaintext = Data((v["plaintext"] as! String).utf8)
        let nonce = try XCTUnwrap(Data(hex: v["nonce"] as! String))
        let blob = try keys.seal(itemId: id, plaintext: plaintext, nonce: nonce)
        XCTAssertEqual(blob.base64EncodedString(), v["blob"] as? String, "same ciphertext as the PC")

        let pcBlob = try XCTUnwrap(Data(base64Encoded: v["blob"] as! String))
        let opened = try XCTUnwrap(keys.open(itemId: id, blob: pcBlob))
        XCTAssertEqual(String(decoding: opened, as: UTF8.self).trimmingCharacters(in: .whitespaces), v["plaintext"] as? String)
        XCTAssertNil(keys.open(itemId: String(repeating: "0", count: 64), blob: pcBlob), "bound to its item id")
    }

    func testPassphraseFormatAndNormalize() {
        let p = SyncCrypto.generatePassphrase()
        XCTAssertEqual(p.count, 25)
        XCTAssertTrue(p.allSatisfy { SyncCrypto.alphabet.contains($0) })
        let f = SyncCrypto.format(p)
        XCTAssertEqual(f.count, 29)
        XCTAssertEqual(SyncCrypto.normalize(f.lowercased()), p)
        XCTAssertEqual(SyncCrypto.normalize("simplebrowser://sync?k=\(f)"), p)
        XCTAssertEqual(SyncCrypto.normalize("OOOOO-IIIII-LLLLL-00000-11111"), "0000011111111110000011111")
        XCTAssertNil(SyncCrypto.normalize("zu kurz"))
    }

    func testPaddingHidesLength() throws {
        let keys = SyncKeys(seed: Data(repeating: 7, count: 32))
        for n in [0, 1, 255, 256, 257, 1000] {
            let blob = try keys.seal(itemId: "x", plaintext: Data(repeating: 65, count: n))
            XCTAssertEqual((blob.count - 28) % 256, 0)
            XCTAssertGreaterThanOrEqual(blob.count - 28, max(n, 1))
        }
    }
}
