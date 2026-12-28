import Foundation
@testable import Orbit

/// Settings as on a new iPhone. Tests have their own storage (see `inTests`), never the app's.
@MainActor func freshSettings() -> Settings {
    Settings.defaults.removePersistentDomain(forName: "orbit.tests")
    let settings = Settings()
    settings.geminiKey = ""; settings.novaToken = ""; settings.deskSecret = ""; settings.webhookToken = ""
    settings.claudeKey = ""; settings.nvidiaKey = ""; settings.ollamaKey = ""; settings.chatGPTAccount = ""; settings.elevenKey = ""
    return settings
}

/// Waits until something is true; false if it never is.
@MainActor func eventually(_ seconds: Double = 10, _ check: () -> Bool) async -> Bool {
    let end = uptime() + seconds
    while uptime() < end { if check() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
    return check()
}
