import FluidAudio
import Foundation

actor Parakeet {
    static let shared = Parakeet()
    private var manager: AsrManager?
    private var loading: Task<AsrManager, Error>?

    func prepare() async throws -> AsrManager {
        if let manager { return manager }
        if let loading { return try await loading.value }
        // Macs that already have v3 keep transcribing with it while Ultra downloads.
        let upgrading = !Self.installed(.ultra) && Self.installed(.v3)
        let task = Task { try await Self.load(upgrading ? .v3 : .ultra) }
        loading = task
        defer { loading = nil }
        let ready = try await task.value
        manager = ready
        if upgrading { Task { await upgrade() } }
        return ready
    }

    private func upgrade() async {
        do { manager = try await Self.load(.ultra) } catch {
            Log.write("parakeet: staying on v3 until the next launch: \(error.localizedDescription)")
        }
    }

    private static func installed(_ version: AsrModelVersion) -> Bool {
        AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: version), version: version)
    }

    private static func load(_ version: AsrModelVersion) async throws -> AsrManager {
        Log.write("parakeet: loading the on-device speech model (\(version))")
        let models = try await AsrModels.downloadAndLoad(version: version)
        let manager = AsrManager()
        try await manager.loadModels(models)
        Log.write("parakeet: ready (\(version))")
        return manager
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        let manager = try await prepare()
        var state = try TdtDecoderState()
        return try await manager.transcribe(samples, decoderState: &state).text
    }

    func transcribe(_ file: URL) async throws -> String {
        let manager = try await prepare()
        var state = try TdtDecoderState()
        return try await manager.transcribe(file, decoderState: &state).text
    }

    static func samples(_ pcm: Data) -> [Float] {
        pcm.withUnsafeBytes { raw in raw.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
    }
}
