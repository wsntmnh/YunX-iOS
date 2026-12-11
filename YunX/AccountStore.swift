import Foundation
import Security

/// 账号 Cookie 存取：iOS Keychain，ThisDeviceOnly，不同步、不进备份。
/// Cookie 必须含 __pus 和 __puus 才算登录态。
@MainActor
final class AccountStore: ObservableObject {

    static let shared = AccountStore()

    @Published private(set) var quarkCookie: String?
    @Published private(set) var ucCookie: String?
    @Published private(set) var quarkNickname: String?
    @Published private(set) var ucNickname: String?

    private let service = "com.shidongliang.yunx"
    private let nicknameKeyPrefix = "yunx.nickname."
    private let refreshKeyPrefix = "yunx.refresh."

    private init() {
        quarkCookie = KeychainHelper.load(service: service, account: "quark-cookie")
        ucCookie = KeychainHelper.load(service: service, account: "uc-cookie")
        quarkNickname = UserDefaults.standard.string(forKey: nicknameKeyPrefix + "quark")
        ucNickname = UserDefaults.standard.string(forKey: nicknameKeyPrefix + "uc")
        PanAPI.shared.cookieSink = { [weak self] platform, merged, _ in
            Task { @MainActor in
                self?.saveCookie(platform: platform, cookie: merged, updateNickname: false)
            }
        }
    }

    func isLoggedIn(_ platform: PanPlatform) -> Bool {
        CookieUtil.isValidCookie(cookie(for: platform))
    }

    func cookie(for platform: PanPlatform) -> String? {
        switch platform {
        case .quark: return quarkCookie
        case .uc: return ucCookie
        }
    }

    func nickname(for platform: PanPlatform) -> String? {
        switch platform {
        case .quark: return quarkNickname
        case .uc: return ucNickname
        }
    }

    /// 保存登录 Cookie（登录成功或会话刷新时调用），随后异步拉昵称
    func saveCookie(platform: PanPlatform, cookie: String, updateNickname: Bool = true) {
        guard CookieUtil.isValidCookie(cookie) else { return }
        KeychainHelper.save(service: service, account: cookieAccount(platform), value: cookie)
        switch platform {
        case .quark: quarkCookie = cookie
        case .uc: ucCookie = cookie
        }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: refreshKeyPrefix + platform.rawValue)
        if updateNickname {
            Task {
                let name = await PanAPI.shared.fetchNickname(platform: platform, cookie: cookie)
                if let name = name {
                    UserDefaults.standard.set(name, forKey: nicknameKeyPrefix + platform.rawValue)
                    switch platform {
                    case .quark: quarkNickname = name
                    case .uc: ucNickname = name
                    }
                }
            }
        }
    }

    func logout(platform: PanPlatform) {
        KeychainHelper.delete(service: service, account: cookieAccount(platform))
        UserDefaults.standard.removeObject(forKey: nicknameKeyPrefix + platform.rawValue)
        UserDefaults.standard.removeObject(forKey: refreshKeyPrefix + platform.rawValue)
        switch platform {
        case .quark:
            quarkCookie = nil
            quarkNickname = nil
        case .uc:
            ucCookie = nil
            ucNickname = nil
        }
    }

    /// 会话刷新：__puus 约 3 小时过期，90 分钟以上的会话先刷新一次
    func refreshIfNeeded(platform: PanPlatform) async {
        guard let cookie = cookie(for: platform), isLoggedIn(platform) else { return }
        let last = UserDefaults.standard.double(forKey: refreshKeyPrefix + platform.rawValue)
        guard Date().timeIntervalSince1970 - last > 90 * 60 else { return }
        if let merged = await PanAPI.shared.refreshSession(platform: platform, cookie: cookie),
           merged != cookie {
            saveCookie(platform: platform, cookie: merged, updateNickname: false)
        }
    }

    /// 登录态失效（31001）时强制刷新一次，返回刷新后的 Cookie，失败返回 nil
    func forceRefresh(platform: PanPlatform) async -> String? {
        guard let cookie = cookie(for: platform) else { return nil }
        guard let merged = await PanAPI.shared.refreshSession(platform: platform, cookie: cookie) else { return nil }
        saveCookie(platform: platform, cookie: merged, updateNickname: false)
        return merged
    }

    private func cookieAccount(_ platform: PanPlatform) -> String {
        platform == .quark ? "quark-cookie" : "uc-cookie"
    }
}

// MARK: - Keychain

enum KeychainHelper {
    static func save(service: String, account: String, value: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }

    static func load(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty else { return nil }
        return value
    }

    static func delete(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
