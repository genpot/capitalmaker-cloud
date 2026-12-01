import Foundation
import LocalAuthentication
import Security
import UIKit
import UserNotifications

final class BiometricLockManager: ObservableObject {
    private let prefKey = "ca_faceid_lock_enabled"
    @Published var isLockEnabled: Bool {
        didSet { UserDefaults.standard.set(isLockEnabled, forKey: prefKey) }
    }
    @Published var isUnlocked: Bool = true
    @Published var authError: String? = nil

    init() {
        let enabled = UserDefaults.standard.bool(forKey: prefKey)
        self.isLockEnabled = enabled
        self.isUnlocked = !enabled
    }

    func authenticateIfEnabled() {
        guard isLockEnabled else {
            isUnlocked = true
            return
        }
        let ctx = LAContext()
        var err: NSError?
        if ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) {
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock CapitalMoon Terminal & Bot Wallets") { success, evalErr in
                DispatchQueue.main.async {
                    if success {
                        self.isUnlocked = true
                        self.authError = nil
                        NativeHaptics.notify(.success)
                    } else {
                        self.isUnlocked = false
                        self.authError = evalErr?.localizedDescription ?? "Authentication required"
                    }
                }
            }
        } else {
            DispatchQueue.main.async {
                self.isUnlocked = true
            }
        }
    }
}

enum KeychainStore {
    private static let service = "com.capitalalpha.capitalmoon"

    static func save(key: String, value: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }

    static func load(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

enum NativeHaptics {
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .medium) {
        DispatchQueue.main.async {
            let gen = UIImpactFeedbackGenerator(style: style)
            gen.prepare()
            gen.impactOccurred()
        }
    }

    static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        DispatchQueue.main.async {
            let gen = UINotificationFeedbackGenerator()
            gen.prepare()
            gen.notificationOccurred(type)
        }
    }
}

enum LocalNotifier {
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    static func send(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }
}
