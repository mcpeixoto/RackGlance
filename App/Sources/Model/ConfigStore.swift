import Foundation
import RackCore

/// Persists AppConfig as JSON under Application Support. Writes are atomic so a crash mid-save
/// never leaves a half-written file that would lose every host on the next launch.
struct ConfigStore: Sendable {
    let directory: URL

    init(directory: URL = ConfigStore.defaultDirectory) {
        self.directory = directory
    }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("RackGlance", isDirectory: true)
    }

    var fileURL: URL { directory.appendingPathComponent("config.json") }

    /// First launch (no file) yields an empty config: hosts are only added deliberately.
    func load() -> AppConfig {
        guard let data = try? Data(contentsOf: fileURL) else { return AppConfig() }
        do {
            return try AppConfig.decode(data)
        } catch {
            // Keep the unreadable file aside so the next save cannot silently destroy it.
            let stamp = Int(Date().timeIntervalSince1970)
            let aside = directory.appendingPathComponent("config.unreadable-\(stamp).json")
            try? FileManager.default.moveItem(at: fileURL, to: aside)
            return AppConfig()
        }
    }

    func save(_ config: AppConfig) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try config.encode().write(to: fileURL, options: .atomic)
    }
}
