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

/// 界面测试用：启动参数 `-cloudReply <base64>` 代替 Claude 或 GPT 的回答，不联网
@MainActor
struct ScriptedCloud: CloudVoice {
    static var reply: Data? { UserDefaults.standard.string(forKey: "cloudReply").flatMap { Data(base64Encoded: $0) } }
    let provider = VoiceProvider.claude
    let reply: Data
    func commands(_ prompt: CloudPrompt) async throws -> [CloudCommand] { try JSONDecoder().decode(CloudAnswer.self, from: reply).actions }
}
#endif
