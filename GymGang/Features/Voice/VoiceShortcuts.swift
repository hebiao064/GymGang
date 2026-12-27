import AppIntents

/// 「用 GymGang 记一组」：Siri 追问成绩并转成文字，手机锁着、戴着耳机也能用
struct LogSetIntent: AppIntent {
    static let title: LocalizedStringResource = "记一组"
    static let description = IntentDescription("告诉 Siri 重量和次数，记到正在进行的训练里。")
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Parameter(title: "成绩", requestValueDialog: IntentDialog(LocalizedStringResource("这一组的重量和次数？")))
    var phrase: String

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let reply: VoiceLogger.Reply
        do {
            reply = try await VoiceLogger.shared.handle(phrase)
        } catch VoiceError.notUnderstood(let text) {
            throw $phrase.needsValueError(IntentDialog(stringLiteral: VoiceError.notUnderstood(text).message + tr("，再说一次重量和次数")))
        }
        let note: VoiceLogger.Note
        switch reply {
        case .done(let done): note = done
        case .check(let proposal):
            try await requestConfirmation(dialog: IntentDialog(stringLiteral: tr("\(proposal.note.text)，对吗？")))
            note = try VoiceLogger.shared.confirm(proposal.action)
        }
        await LiveActivityController.flush()
        return .result(dialog: IntentDialog(stringLiteral: tr("记好了，\(note.text)")))
    }
}

extension VoiceError: CustomLocalizedStringResourceConvertible {
    /// 已经按界面语言翻译好，系统找不到对应的键就会原样显示
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: message) }
}

/// Siri 的固定说法，以及操作按钮、快捷指令里能直接选的项目。英文说法在 en.lproj/AppShortcuts.strings。
struct GymGangShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RecordSetIntent(), phrases: [
            "用\(.applicationName)说一组",                                     // l10n: AppShortcuts.strings
        ], shortTitle: LocalizedStringResource("说一组"), systemImageName: "mic.fill")
        AppShortcut(intent: LogSetIntent(), phrases: [
            "用\(.applicationName)记一组",                                     // l10n: AppShortcuts.strings
            "\(.applicationName)记一组",                                       // l10n: AppShortcuts.strings
            "在\(.applicationName)记一组",                                     // l10n: AppShortcuts.strings
        ], shortTitle: LocalizedStringResource("记一组"), systemImageName: "dumbbell.fill")
    }
}
