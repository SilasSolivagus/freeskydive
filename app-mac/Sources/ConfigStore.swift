import Foundation

struct AppConfig: Codable, Equatable, Sendable {
    var apiBase: String = "http://localhost:11434/v1"
    var apiKey: String = ""
    var model: String = "qwen2.5vl:7b"
    var coordMode: String = "auto"
    var privacyApps: String = ""
    var mockMode: Bool = false
    var capsuleX: Double?
    var capsuleY: Double?
}

struct ModelPreset: Identifiable, Sendable {
    let id: String
    let title: String
    let apiBase: String
    let model: String
    let coordMode: String
}

enum ConfigStore {
    static let presets: [ModelPreset] = [
        ModelPreset(id: "deepseek", title: "DeepSeek", apiBase: "https://api.deepseek.com/v1", model: "deepseek-v4.1-flash", coordMode: "pixel"),
        ModelPreset(id: "openai", title: "OpenAI", apiBase: "https://api.openai.com/v1", model: "gpt-4.1", coordMode: "norm1000"),
        ModelPreset(id: "gemini", title: "Gemini", apiBase: "https://generativelanguage.googleapis.com/v1beta/openai", model: "gemini-2.5-flash", coordMode: "norm1000"),
        ModelPreset(id: "ollama", title: "Ollama", apiBase: "http://localhost:11434/v1", model: "qwen2.5vl:7b", coordMode: "pixel")
    ]

    static var configURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/freeskydive/config.json")
    }

    static func load() -> AppConfig {
        guard let data = try? Data(contentsOf: configURL),
              let cfg = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return AppConfig()
        }
        return cfg
    }

    static func save(_ config: AppConfig) {
        let dir = configURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(config) else { return }
        try? data.write(to: configURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)
    }
}
