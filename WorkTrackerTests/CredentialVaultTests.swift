import XCTest
@testable import WorkTracker

/// 本机加密凭据容器（品牌方登录凭据、IPA 签名历史与证书）的回归测试。
/// 授权、下载中心与更新信任相关用例随对应功能一并移除。
final class CredentialVaultTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("worktracker-vault-test-" + UUID().uuidString, isDirectory: true)
        CredentialVault.storageDirectoryOverrideForTesting = directory
    }

    override func tearDownWithError() throws {
        CredentialVault.storageDirectoryOverrideForTesting = nil
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func testVaultRoundTripKeepsAllAccountsAcrossWrites() throws {
        try CredentialVault.save("private-apple-id@example.invalid", account: "test-ipa-account")
        XCTAssertEqual(CredentialVault.load("test-ipa-account"), "private-apple-id@example.invalid")

        let before = try Data(contentsOf: directory.appendingPathComponent("credentials.aes256"))
        XCTAssertNil(before.range(of: Data("private-apple-id@example.invalid".utf8)), "凭据不得以明文落盘")

        try CredentialVault.save("another-value", account: "test-second")
        let after = try Data(contentsOf: directory.appendingPathComponent("credentials.aes256"))
        XCTAssertNotEqual(before, after)
        XCTAssertEqual(CredentialVault.load("test-ipa-account"), "private-apple-id@example.invalid")
        XCTAssertEqual(CredentialVault.load("test-second"), "another-value")

        try CredentialVault.save(nil, account: "test-second")
        XCTAssertFalse(CredentialVault.accounts(prefix: "test-").contains("test-second"))
        XCTAssertEqual(CredentialVault.load("test-ipa-account"), "private-apple-id@example.invalid")

        let permissions = try FileManager.default
            .attributesOfItem(atPath: directory.appendingPathComponent("auto-unlock.material").path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
    }

    func testTamperedCiphertextFailsClosedAndIsNotOverwritten() throws {
        try CredentialVault.save("secret", account: "test-secret")
        let url = directory.appendingPathComponent("credentials.aes256")
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        var ciphertext = Data(base64Encoded: json["sealed"] as! String)!
        ciphertext[ciphertext.count - 1] ^= 1
        json["sealed"] = ciphertext.base64EncodedString()
        let broken = try JSONSerialization.data(withJSONObject: json)
        try broken.write(to: url)

        XCTAssertNil(CredentialVault.load("test-secret"))
        XCTAssertThrowsError(try CredentialVault.save("new", account: "test-secret"))
        XCTAssertEqual(try Data(contentsOf: url), broken, "损坏的容器不允许被覆盖")
    }

    func testMissingUnlockMaterialNeverReplacesAnExistingVault() throws {
        try CredentialVault.save("secret", account: "test-secret")
        let url = directory.appendingPathComponent("credentials.aes256")
        let before = try Data(contentsOf: url)
        try FileManager.default.removeItem(at: directory.appendingPathComponent("auto-unlock.material"))

        XCTAssertThrowsError(try CredentialVault.save("other", account: "test-secret"))
        XCTAssertEqual(try Data(contentsOf: url), before)
    }
}
