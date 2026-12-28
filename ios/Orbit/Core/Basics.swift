import Foundation
import os
import Security

nonisolated let log = Logger(subsystem: "com.darkomitru.orbit", category: "orbit")

extension Comparable {
    nonisolated func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

/// A clock that never jumps (unlike the wall clock when the phone syncs its time). Seconds.
nonisolated func uptime() -> Double { ProcessInfo.processInfo.systemUptime }

/// Dates as plain text the way Orbit stores them ("2026-10-28").
nonisolated enum Day {
    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }
    static func text(_ date: Date = .now) -> String { formatter("yyyy-MM-dd").string(from: date) }
    static func monthDay(_ date: Date = .now) -> String { formatter("MM-dd").string(from: date) }
    static func stamp(_ date: Date = .now) -> String { formatter("yyyy-MM-dd HH:mm").string(from: date) }
    static func date(_ text: String) -> Date? { formatter("yyyy-MM-dd").date(from: text) }
    static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
}

/// A value shared between threads (audio, camera, Bluetooth), guarded by a lock.
nonisolated final class Shared<Value: Sendable>: Sendable {
    private let lock: OSAllocatedUnfairLock<Value>
    init(_ value: Value) { lock = OSAllocatedUnfairLock(initialState: value) }
    var value: Value {
        get { lock.withLock { $0 } }
        set { lock.withLock { $0 = newValue } }
    }
    func change<R: Sendable>(_ body: @Sendable (inout Value) -> R) -> R { lock.withLock(body) }
}

/// API keys and tokens. They stay on this iPhone: never in backups that go to another device, never in iCloud.
nonisolated enum Keychain {
    private static let service = "com.darkomitru.orbit" + (inTests ? ".tests" : "")

    private static func query(_ key: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: key]
    }

    static func read(_ key: String) -> String? {
        var q = query(key)
        q[kSecReturnData] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func write(_ value: String, for key: String) -> Bool {
        SecItemDelete(query(key) as CFDictionary)
        if value.isEmpty { return true }
        var q = query(key)
        q[kSecValueData] = Data(value.utf8)
        // Readable after the first unlock, so a dimmed desk companion can still reconnect
        q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(q as CFDictionary, nil)
        if status != errSecSuccess { log.error("Keychain write failed: \(status)") }
        return status == errSecSuccess
    }
}

/// Running unit tests: they get settings and a Keychain corner of their own, and the app itself stays asleep.
nonisolated let inTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

/// JSON without ceremony, for APIs whose shape varies.
nonisolated enum JSON {
    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
    static func object(_ text: String) -> [String: Any]? { object(Data(text.utf8)) }
    static func data(_ value: Any) -> Data { (try? JSONSerialization.data(withJSONObject: value)) ?? Data("{}".utf8) }
    static func text(_ value: Any) -> String { String(decoding: data(value), as: UTF8.self) }
}

extension Dictionary where Key == String, Value == Any {
    nonisolated func string(_ key: String) -> String {
        if let s = self[key] as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = self[key] as? NSNumber { return n.stringValue }
        return ""
    }
    nonisolated func number(_ key: String) -> Double? {
        (self[key] as? NSNumber)?.doubleValue ?? (self[key] as? String).flatMap(Double.init)
    }
    nonisolated func bool(_ key: String) -> Bool? { (self[key] as? NSNumber)?.boolValue }
    nonisolated func object(_ key: String) -> [String: Any]? { self[key] as? [String: Any] }
    nonisolated func list(_ key: String) -> [[String: Any]] { self[key] as? [[String: Any]] ?? [] }
}

/// A problem with words a person can act on.
struct OrbitError: LocalizedError, Sendable {
    let message: String
    nonisolated init(_ message: String) { self.message = message }
    nonisolated var errorDescription: String? { message }
}
