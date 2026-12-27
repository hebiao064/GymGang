#if DEBUG
import Foundation

/// 界面测试用：启动参数 `-say 80公斤8个` 代替麦克风，逐字「听到」这句话
@MainActor
final class ScriptedSpeech: SpeechSource {
    static var line: String? { UserDefaults.standard.string(forKey: "say") }
    private var heard = ""
    private var task: Task<Void, Never>?

    func start(hints: [String], onEvent: @escaping @MainActor (SpeechEvent) -> Void) async throws {
        heard = ""
        task = Task {
            for character in Self.line ?? "" {
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                heard.append(character)
                onEvent(.text(heard))
            }
        }
    }
    func finish() async -> [String] {
        task?.cancel()
        return heard.isEmpty ? [] : [heard]
    }
    func close(_ tone: CuePlayer.Tone?) { task?.cancel() }
}
#endif
