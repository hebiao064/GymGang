import Foundation

/// 没连上或没答好的原因
enum CloudError: String, Error, Codable {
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
    /// 开始听的时候先把连接接通
    func warmUp()
}
extension CloudVoice {
    func warmUp() {}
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

    func commands(_ prompt: CloudPrompt) async throws -> [CloudCommand] { try await actions(body(prompt)) }

    func answer(_ request: CloudRequest) async throws -> String { try await ask(body(request)) { $0 } }

    /// 真的问一句很短的话，和说话时走同一条路。只查型号的话，没余额、答不出来都看不出来
    func check() async throws { _ = try await actions(body(Self.trial)) }

    func warmUp() {
        guard let request = request("models/\(model.id)", timeout: CloudLine.patience.silence) else { return }
        CloudLine.warmUp(request)
    }

    private func actions(_ body: String) async throws -> [CloudCommand] {
        try await ask(body) { try? JSONDecoder().decode(CloudAnswer.self, from: Data($0.utf8)).actions }
    }

    /// 改短了，花不到一美分；回答的格式和训练时一样。l10n: 给模型看的，不是界面文字
    static let trial = CloudRequest(
        system: "A lifter says one sentence to a gym app. Return the action for it. \"log\" is a set that is done, with one row in sets. Fill fields you do not use with \"\", [], -1, false or \"none\".",
        user: "60 kg for 10 reps, done", schema: CloudPrompt.schema, name: "actions")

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

    private func request(_ path: String, body: String? = nil, timeout: TimeInterval) -> URLRequest? {
        guard let url = URL(string: "\(root)/\(path)") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: timeout)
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
        return request
    }

    /// 问一次，读出回答。连接断了就换条新的再问一次；只有读出来的这一份回答会用，不会记两次
    private func ask<Answer>(_ body: String, _ read: (String) -> Answer?) async throws -> Answer {
        let start = Date()
        var attempt = 1
        func failed(_ reason: CloudError, code: Int? = nil, status: Int? = nil) -> CloudError {
            CloudFailure.last = .init(provider: provider.rawValue, reason: reason, code: code, status: status, seconds: Date().timeIntervalSince(start), attempt: attempt, date: Date())
            return reason
        }
        while true {
            let left = CloudLine.patience.total - Date().timeIntervalSince(start)
            guard let request = request(provider == .claude ? "messages" : "responses", body: body, timeout: min(CloudLine.patience.silence, left)) else { throw failed(.offline) }
            let data: Data, response: URLResponse
            do { (data, response) = try await CloudLine.data(for: request) } catch {
                let code = (error as? URLError)?.code
                // 是我们自己不要了，不是没连上
                if Task.isCancelled || code == .cancelled || error is CancellationError { throw CancellationError() }
                guard attempt == 1, CloudLine.isBroken(error), Date().timeIntervalSince(start) < CloudLine.patience.total * 0.8 else { throw failed(code == .timedOut ? .slow : .offline, code: code?.rawValue ?? (error as NSError).code) }
                attempt = 2
                CloudLine.renew()
                // 正在从 Wi-Fi 换到蜂窝，给它一点时间
                if code == .notConnectedToInternet { try await Task.sleep(for: .seconds(0.5)) }
                continue
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else { throw failed(Self.problem(status, data), status: status) }
            guard let text = Self.text(data, provider), let answer = read(text) else { throw failed(.badAnswer, status: status) }
            if CloudFailure.last?.provider == provider.rawValue { CloudFailure.last?.isOver = true }
            return answer
        }
    }

    private static func quoted(_ text: String) -> String {
        (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }
}
