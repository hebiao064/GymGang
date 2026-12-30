import Foundation

/// 可以选的型号。加新型号只在 VoiceProvider.models 里加一行。
struct VoiceModel: Identifiable, Hashable {
    /// 接口里用的型号名
    let id: String
    let name: String
    /// 没测过就是 nil
    var score: VoiceScore?
}

/// 用同一批句子、App 的真实代码测出来的成绩（2026-12-27）。换了 CloudPrompt 里的说明或者加了型号，要重新测。
struct VoiceScore: Hashable {
    /// 句数：整句全对、改错了东西。其余的是反问、没听懂或者只做了一部分。
    let right: Int, wrong: Int
    /// 从说完到有结果，中位数
    let seconds: Double
    /// 说 30 句大约多少美元；免费是 0
    let dollars: Double

    static let sentences = 120
}

/// 谁来理解说的话。语音转文字始终由苹果完成，这里只管转好之后的意思。
/// 加一家新厂商：在这里加一项，再到 CloudAPI 里写怎么发请求、怎么读回答。
enum VoiceProvider: String, CaseIterable, Identifiable {
    case onDevice, claude, gpt
    var id: String { rawValue }

    var title: String {
        switch self {
        case .onDevice: tr("Apple 本机")
        case .claude: "Claude"
        case .gpt: "GPT"
        }
    }
    var company: String {
        switch self {
        case .onDevice: "Apple"
        case .claude: "Anthropic"
        case .gpt: "OpenAI"
        }
    }
    /// 第一个是默认的
    var models: [VoiceModel] {
        switch self {
        case .onDevice: []
        case .claude: [
            VoiceModel(id: "claude-sonnet-5-6", name: "Sonnet 5.6", score: .init(right: 117, wrong: 1, seconds: 1.4, dollars: 0.1)),
            VoiceModel(id: "claude-haiku-5-5", name: "Haiku 5.5", score: .init(right: 111, wrong: 3, seconds: 2.3, dollars: 0.008)),
            VoiceModel(id: "claude-opus-5-6", name: "Opus 5.6", score: .init(right: 120, wrong: 0, seconds: 1.5, dollars: 0.16)),
        ]
        case .gpt: [
            // 默认用 Terra：367 句的跑分里和 Sol 分不出高低（全对 98.6% 和 99.2%），费用约一半
            VoiceModel(id: "gpt-6.1-terra", name: "GPT-6.1 Terra", score: .init(right: 119, wrong: 0, seconds: 1.6, dollars: 0.03)),
            VoiceModel(id: "gpt-6.2-sol", name: "GPT-6.2 Sol", score: .init(right: 116, wrong: 0, seconds: 1.2, dollars: 0.05)),
            VoiceModel(id: "gpt-6-luna", name: "GPT-6 Luna", score: .init(right: 110, wrong: 6, seconds: 1.6, dollars: 0.004)),
            VoiceModel(id: "gpt-6.3-astra", name: "GPT-6.3 Astra", score: .init(right: 119, wrong: 0, seconds: 2.0, dollars: 0.21)),
        ]
        }
    }
    /// 不分型号时的成绩
    var ownScore: VoiceScore? { self == .onDevice ? .init(right: 43, wrong: 30, seconds: 1.9, dollars: 0) : nil }
    /// 在哪里申请 key
    var keyPage: URL? {
        switch self {
        case .onDevice: nil
        case .claude: URL(string: "https://platform.claude.com/settings/keys")
        case .gpt: URL(string: "https://platform.openai.com/api-keys")
        }
    }
    var privacyPage: URL? {
        switch self {
        case .onDevice: nil
        case .claude: URL(string: "https://www.anthropic.com/legal/privacy")
        case .gpt: URL(string: "https://openai.com/policies/privacy-policy")
        }
    }

    // MARK: 用户的设置

    /// 用户自己的 API key，只在这台手机的钥匙串里
    var key: KeychainItem { KeychainItem(service: "voice-key", account: rawValue) }

    var hasConsent: Bool {
        get { UserDefaults.standard.bool(forKey: Pref.voiceConsent + rawValue) }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: Pref.voiceConsent + rawValue) }
    }
    /// 没在训练时说的话也发过去，会带上模板的名字。nil 是还没问过：以前同意的只是训练中的内容
    var sendsHome: Bool? {
        get { UserDefaults.standard.object(forKey: Pref.voiceHomeConsent + rawValue) as? Bool ?? (UserDefaults.standard.string(forKey: Pref.voiceHomeConsent + rawValue).map { ($0 as NSString).boolValue }) }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: Pref.voiceHomeConsent + rawValue) }
    }
    /// 选过的型号下架了就回到默认的
    var model: VoiceModel? {
        get {
            let id = UserDefaults.standard.string(forKey: Pref.voiceModel + rawValue)
            return models.first { $0.id == id } ?? models.first
        }
        nonmutating set { UserDefaults.standard.set(newValue?.id, forKey: Pref.voiceModel + rawValue) }
    }

    /// 这个地区能选的
    static var allowed: [VoiceProvider] { StoreRegion.allowsCloudVoice ? allCases : [.onDevice] }
    static var current: VoiceProvider {
        get {
            let chosen = UserDefaults.standard.string(forKey: Pref.voiceProvider).flatMap(VoiceProvider.init) ?? .onDevice
            return allowed.contains(chosen) ? chosen : .onDevice
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: Pref.voiceProvider)
            UserDefaults.standard.removeObject(forKey: Pref.voiceProblem)
        }
    }
}
