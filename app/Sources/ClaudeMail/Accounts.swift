import ClaudeMailCore
import Foundation
import Security

struct Account: Codable, Equatable, Identifiable {
    var id: String { email }
    var email: String
    var label: String
    var refreshToken: String
    var color: Int
}

/// Keychain にまとめて 1 つで置く。分けると、更新のたびに確認が何度も出るため。
struct Vault: Codable, Equatable {
    var client: OAuthClient?
    var accounts: [Account] = []
}

protocol VaultStore {
    func load() throws -> Vault
    func save(_ vault: Vault) throws
}

struct KeychainStore: VaultStore {
    var service = "io.github.barista9409.mailer"
    private var query: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "google"] }

    func load() throws -> Vault {
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &item)
        if status == errSecItemNotFound { return Vault() }
        guard status == errSecSuccess, let data = item as? Data else { throw Self.error(status) }
        return try JSONDecoder().decode(Vault.self, from: data)
    }

    func save(_ vault: Vault) throws {
        let data = try JSONEncoder().encode(vault)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging([kSecValueData: data, kSecAttrLabel: "ClaudeMail の Google ログイン"]) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Self.error(status) }
    }

    /// 消して作り直し、この版を持ち主にする。
    func replace(_ vault: Vault) throws {
        guard vault != Vault() else { return }
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.error(status) }
        try save(vault)
    }

    private static func error(_ status: OSStatus) -> GoogleError {
        GoogleError("キーチェーンを使えませんでした（\(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)")）。ClaudeMail を開き直し、確認が出たら「常に許可」を選んでください。")
    }
}

/// 自動テスト用。本物の Keychain には触らない。
final class MemoryStore: VaultStore {
    private var vault: Vault
    init(_ vault: Vault) { self.vault = vault }
    func load() -> Vault { vault }
    func save(_ vault: Vault) { self.vault = vault }
}
