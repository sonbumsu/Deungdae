import Foundation
import Security

/// 서버 주소와 관리자 토큰. 주소는 앱 그룹 UserDefaults에, 토큰은 키체인에 둔다 (위젯과 공유).
public struct Credentials: Equatable, Sendable {
    public var serverURL: URL
    public var token: String

    public init(serverURL: URL, token: String) {
        self.serverURL = serverURL
        self.token = token
    }

    public static let defaultServerURL = URL(string: "https://deungdae-server-latest.onrender.com")!
}

public protocol CredentialStore: Sendable {
    func load() -> Credentials?
    func save(_ credentials: Credentials) throws
    func clear()
}

public struct KeychainError: Error, Equatable {
    public var status: OSStatus
}

/// 실제 저장소. 키체인 공유 그룹(`accessGroup`)을 쓸 수 없으면(서명 없이 돌린 경우) 앱 자신의 키체인에 저장한다.
public struct KeychainCredentialStore: CredentialStore {
    private let service = "com.sonbumsu.lighthouse.admin-token"
    private let accessGroup: String?
    private let defaultsSuite: String?

    /// - Parameters:
    ///   - accessGroup: 앱과 위젯이 같이 쓰는 키체인 그룹 ("팀ID.com.sonbumsu.lighthouse")
    ///   - defaultsSuite: 서버 주소를 넣을 UserDefaults (보통 앱 그룹)
    public init(accessGroup: String?, defaultsSuite: String? = ResponseCache.appGroup) {
        self.accessGroup = accessGroup
        self.defaultsSuite = defaultsSuite
    }

    private var defaults: UserDefaults { defaultsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

    public func load() -> Credentials? {
        guard let urlString = defaults.string(forKey: "serverURL"), let url = URL(string: urlString),
              let token = readToken() else { return nil }
        return Credentials(serverURL: url, token: token)
    }

    public func save(_ credentials: Credentials) throws {
        try writeToken(credentials.token)
        defaults.set(credentials.serverURL.absoluteString, forKey: "serverURL")
    }

    public func clear() {
        for group in groups {
            SecItemDelete(query(group: group) as CFDictionary)
        }
        defaults.removeObject(forKey: "serverURL")
    }

    /// 공유 그룹을 먼저, 안 되면 기본 그룹
    private var groups: [String?] { accessGroup == nil ? [nil] : [accessGroup, nil] }

    private func query(group: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "admin",
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let group { query[kSecAttrAccessGroup as String] = group }
        return query
    }

    private func readToken() -> String? {
        for group in groups {
            var query = query(group: group)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
               let data = result as? Data, let token = String(data: data, encoding: .utf8) {
                return token
            }
        }
        return nil
    }

    private func writeToken(_ token: String) throws {
        var lastStatus = errSecSuccess
        for group in groups {
            let query = query(group: group)
            SecItemDelete(query as CFDictionary)
            var item = query
            item[kSecValueData as String] = Data(token.utf8)
            // 잠금 해제 후에는 위젯이 백그라운드에서도 읽을 수 있게
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            lastStatus = SecItemAdd(item as CFDictionary, nil)
            if lastStatus == errSecSuccess { return }
            // errSecMissingEntitlement(-34018): 공유 그룹 권한 없음 → 기본 그룹으로 다시
        }
        throw KeychainError(status: lastStatus)
    }
}

/// 시험·미리보기용
public final class InMemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Credentials?

    public init(_ credentials: Credentials? = nil) { stored = credentials }

    public func load() -> Credentials? { lock.withLock { stored } }
    public func save(_ credentials: Credentials) throws { lock.withLock { stored = credentials } }
    public func clear() { lock.withLock { stored = nil } }
}

extension KeychainCredentialStore {
    /// Info.plist의 `LighthouseKeychainGroup`("$(AppIdentifierPrefix)com.sonbumsu.lighthouse")을 쓴다.
    /// 팀 없이 빌드하면 앞부분이 비어 "com.sonbumsu.lighthouse"만 남는데, 그때는 공유 그룹 없이 저장한다.
    public static func fromBundle(_ bundle: Bundle = .main) -> KeychainCredentialStore {
        let group = bundle.object(forInfoDictionaryKey: "LighthouseKeychainGroup") as? String
        let hasTeamPrefix = group.map { $0.split(separator: ".").first?.count == 10 } ?? false
        return KeychainCredentialStore(accessGroup: hasTeamPrefix ? group : nil)
    }
}
