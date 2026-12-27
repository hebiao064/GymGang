#if os(iOS)
import AppIntents

/// 锁屏卡片、控制中心和操作按钮发出的命令。按钮画在小组件进程里，按下后系统会让 App 在后台执行，由 App 启动时填好的 handler 处理。
enum VoiceCommand: String {
    case record, finish, confirm, cancel, undo

    @MainActor static var handler: ((VoiceCommand) async throws -> Void)?
}

/// 提示用户可以怎么说
enum VoiceExample {
    static var text: String { tr("例如「每边 20，10 个」「加深蹲，4 组 8 个」") }
}

/// 开始听。系统要求录音期间一直显示实时活动。
struct RecordSetIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "说一组"
    static let description = IntentDescription("说出重量和次数，记到正在进行的训练里。")

    @MainActor func perform() async throws -> some IntentResult {
        try await VoiceCommand.handler?(.record)
        return .result()
    }
}

/// 听的过程中和听完之后的按钮：说完了、记录、取消、撤销
struct VoiceActionIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "语音记组"
    static let isDiscoverable = false
    @Parameter(title: "操作") var action: String

    init() {}
    init(_ command: VoiceCommand) { action = command.rawValue }

    @MainActor func perform() async throws -> some IntentResult {
        if let command = VoiceCommand(rawValue: action) { try await VoiceCommand.handler?(command) }
        return .result()
    }
}
#endif
