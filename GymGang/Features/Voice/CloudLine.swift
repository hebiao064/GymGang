import Foundation

/// 通往 Claude、GPT 的连接。点话筒时先接通，说完马上能用；断了就整条换新的
@MainActor
enum CloudLine {
    /// 不缓存、不存 Cookie，内容不落盘
    private static func open() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = patience.silence
        config.timeoutIntervalForResource = patience.total
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }
    /// 对方一直没动静等多久；从发出去到放弃一共多久，重试也算在里面。测试里改短
    static var patience = (silence: 8.0, total: 10.0) { didSet { renew() } }
    private static var session = open()
    /// 正在接通，从什么时候开始的
    private static var warming: Date?

    /// 老的连接不再用。上面还没走完的请求自己走完
    static func renew() {
        session.finishTasksAndInvalidate()
        (session, warming) = (open(), nil)
    }

    /// 先接通。连接早就断了的话，这时就会发现并换掉，不用等到说完
    static func warmUp(_ request: URLRequest) {
        let start = Date()
        warming = start
        Task {
            do { _ = try await session.data(for: request) } catch {
                guard warming == start, isBroken(error) else { return }
                renew()
                _ = try? await session.data(for: request)
            }
            if warming == start { warming = nil }
        }
    }

    static func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        // 接了这么久还没接通，多半是换过网络，等它只会等到超时
        if let warming, Date().timeIntervalSince(warming) > 1.5 { renew() }
        return try await session.data(for: request)
    }

    /// 连接断了、网络刚切换。换条新的多半就好
    static func isBroken(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        return [.networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet, .secureConnectionFailed, .badServerResponse, .cannotParseResponse].contains(code)
    }
}

/// 上一次没问成的原因，给设置页看。只存在这台手机上，不记说了什么，也不记 key
struct CloudFailure: Codable, Equatable {
    var provider: String
    var reason: CloudError
    /// 系统给的网络错误编号，例如 -1005 是连接断开
    var code: Int?
    /// 对方回了话时的 HTTP 状态码
    var status: Int?
    var seconds: Double
    /// 第几次尝试时失败的
    var attempt: Int
    var date: Date
    /// 之后真的问成过，不只是关掉了提示
    var isOver = false

    static var last: CloudFailure? {
        get { UserDefaults.standard.data(forKey: Pref.voiceFailure).flatMap { try? JSONDecoder().decode(CloudFailure.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Pref.voiceFailure) }
    }

    /// 「网络错误 -1005 · 用了 0.4 秒 · 试了 2 次」
    var detail: String {
        [code.map { tr("网络错误 \("\($0)")") }, status.map { tr("状态码 \("\($0)")") }, tr("用了 \(seconds.formatted(.number.precision(.fractionLength(1)))) 秒"), attempt > 1 ? tr("试了 \(attempt) 次") : nil].compactMap { $0 }.joined(separator: " · ")
    }
}
