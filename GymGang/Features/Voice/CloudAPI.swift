import Foundation

/// 没连上或没答好的原因
enum CloudError: Error, Equatable {
    case badKey, noCredit, busy, offline, slow, noModel, badAnswer

    func message(_ provider: VoiceProvider) -> String {
        let name = provider.title
        return switch self {
        case .badKey: tr("\(name) 的 key 不能用")
        case .noCredit: tr("\(name) 账号没有余额了")
        case .busy: tr("\(name) 现在太忙")
        case .offline: tr("没连上 \(name)")
        case .slow: tr("\(name) 太久没回答")
        case .noModel: tr("这个 \(name) 账号用不了选的型号")
        case .badAnswer: tr("\(name) 没给出能用的回答")
        }
    }
}

/// 测试里换成假的
@MainActor
protocol CloudVoice {
    var provider: VoiceProvider { get }
    func commands(_ prompt: CloudPrompt) async throws -> [CloudCommand]
    /// 训练以外的问题，返回按 schema 写的 JSON
    func answer(_ request: CloudRequest) async throws -> String
}
extension CloudVoice {
    func answer(_ request: CloudRequest) async throws -> String { throw CloudError.badAnswer }
}

/// 用用户自己的 key 直接找模型厂商，不经过我们的服务器
struct CloudAPI: CloudVoice {
    let provider: VoiceProvider
    let model: VoiceModel
    let key: String

    /// 测试时经过电脑上的转发程序，key 不进模拟器
    private static var relay: String? {
        #if DEBUG
        UserDefaults.standard.string(forKey: "voiceRelay")
        #else
        nil
        #endif
    }

    /// 选了云端、同意过、也填了 key 才有
    static func current() -> CloudAPI? {
        let provider = VoiceProvider.current
        guard provider != .onDevice, provider.hasConsent, let model = provider.model, let key = relay == nil ? provider.key.read() : "relay" else { return nil }
        return CloudAPI(provider: provider, model: model, key: key)
    }

    /// 不缓存、不存 Cookie，内容不落盘
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 10
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    func commands(_ prompt: CloudPrompt) async throws -> [CloudCommand] {
        let data = try await send(provider == .claude ? "messages" : "responses", body: body(prompt))
        guard let text = Self.text(data, provider), let answer = try? JSONDecoder().decode(CloudAnswer.self, from: Data(text.utf8)) else { throw CloudError.badAnswer }
        return answer.actions
    }

    func answer(_ request: CloudRequest) async throws -> String {
        let data = try await send(provider == .claude ? "messages" : "responses", body: body(request))
        guard let text = Self.text(data, provider) else { throw CloudError.badAnswer }
        return text
    }

    /// 查一下型号信息，不花钱，能知道 key 对不对、能不能用这个型号
    func check() async throws { _ = try await send("models/\(model.id)", body: nil) }

    // MARK: - 两家不同的地方

    private var root: String {
        if let relay = Self.relay { return "\(relay)/\(provider.rawValue)" }
        return provider == .claude ? "https://api.anthropic.com/v1" : "https://api.openai.com/v1"
    }

    /// 不变的说明都标上缓存，之后每句便宜很多。GPT 的说明不能放在 instructions 里：GPT-6.2 起那里不进缓存。
    func body(_ prompt: CloudPrompt) -> String { body(.init(system: prompt.system, user: prompt.user, schema: CloudPrompt.schema, name: "actions")) }
    func body(_ prompt: CloudRequest) -> String {
        let (model, system, user) = (Self.quoted(model.id), Self.quoted(prompt.system), Self.quoted(prompt.user))
        return provider == .claude
            ? #"{"model":\#(model),"max_tokens":4000,"system":[{"type":"text","text":\#(system),"cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":\#(user)}],"output_config":{"effort":"low","format":{"type":"json_schema","schema":\#(prompt.schema)}}}"#
            : #"{"model":\#(model),"store":false,"max_output_tokens":4000,"reasoning":{"effort":"low"},"input":[{"role":"developer","content":[{"type":"input_text","text":\#(system),"prompt_cache_breakpoint":{"mode":"explicit"}}]},{"role":"user","content":\#(user)}],"prompt_cache_options":{"mode":"explicit"},"text":{"format":{"type":"json_schema","name":"\#(prompt.name)","strict":true,"schema":\#(prompt.schema)}}}"#
    }

    /// 没答完或者拒绝回答时返回 nil
    static func text(_ data: Data, _ provider: VoiceProvider) -> String? {
        struct Part: Decodable { var type: String?, text: String? }
        if provider == .claude {
            struct Reply: Decodable { var stop_reason: String?, content: [Part] }
            guard let reply = try? JSONDecoder().decode(Reply.self, from: data), reply.stop_reason == "end_turn" else { return nil }
            return reply.content.filter { $0.type == "text" }.compactMap(\.text).joined()
        }
        struct Item: Decodable { var type: String?, content: [Part]? }
        struct Reply: Decodable { var status: String?, output: [Item] }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data), reply.status == "completed" else { return nil }
        return reply.output.filter { $0.type == "message" }.flatMap { $0.content ?? [] }.filter { $0.type == "output_text" }.compactMap(\.text).joined()
    }

    static func problem(_ status: Int, _ data: Data) -> CloudError {
        let text = String(decoding: data.prefix(2000), as: UTF8.self).lowercased()
        if text.contains("credit balance") || text.contains("insufficient_quota") || text.contains("billing") { return .noCredit }
        return switch status {
        case 401, 403: .badKey
        case 404: .noModel
        case 429, 500...: .busy
        default: .badAnswer
        }
    }

    // MARK: - 请求

    private func send(_ path: String, body: String?) async throws -> Data {
        guard let url = URL(string: "\(root)/\(path)") else { throw CloudError.offline }
        var request = URLRequest(url: url)
        if provider == .claude {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        } else {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = Data(body.utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await Self.session.data(for: request) } catch {
            throw (error as? URLError)?.code == .timedOut ? CloudError.slow : .offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Self.problem(status, data) }
        return data
    }

    private static func quoted(_ text: String) -> String {
        (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }
}
