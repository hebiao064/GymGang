import Foundation
import Network

/// 假的 Claude、GPT 服务器，只在本机：按安排好的方式回答，用来测断线、慢、没余额。不联网，也不用 key
final class FakeServer: @unchecked Sendable {
    enum Move {
        case reply(Int, String)
        /// 过几秒才回答
        case slow(Double, String)
        /// 收到就断开，不回答
        case drop
        /// 说好有很多，只给一半就断开
        case half(String)
        /// 收下，一直不回答
        case hang
    }
    struct Seen: Equatable { let method: String, path: String, body: String, connection: Int }

    /// 按顺序用，用完了都按最后一个
    private var moves: [Move]
    /// 只管 GET 的；没安排就回 200
    private var warmMoves: [Move] = []
    private var all: [Seen] = [], opened = 0
    private var connections: [NWConnection] = []
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "fake-server")
    private let listener: NWListener

    init(_ moves: Move..., warm: [Move] = []) throws {
        (self.moves, warmMoves) = (moves, warm)
        let options = NWParameters.tcp
        options.requiredInterfaceType = .loopback
        listener = try NWListener(using: options, on: .any)
        listener.newConnectionHandler = { [weak self] in self?.open($0) }
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
    }

    var address: String { "http://127.0.0.1:\(listener.port?.rawValue ?? 0)" }
    var seen: [Seen] { lock.withLock { all } }
    /// 真正问话的那些
    var asked: [Seen] { seen.filter { $0.method == "POST" } }
    func then(_ moves: Move...) { lock.withLock { self.moves = moves } }
    func stop() {
        listener.cancel()
        lock.withLock { connections }.forEach { $0.forceCancel() }
    }

    private func open(_ connection: NWConnection) {
        let number = lock.withLock { opened += 1; connections.append(connection); return opened }
        connection.start(queue: queue)
        read(connection, number, Data())
    }

    private func read(_ connection: NWConnection, _ number: Int, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isOver, error in
            guard let self else { return }
            var buffer = before + (data ?? Data())
            while let (seen, rest) = Self.request(buffer, number) {
                buffer = rest
                answer(seen, connection)
            }
            if error == nil, !isOver { read(connection, number, buffer) }
        }
    }

    /// 收齐一个请求才算
    private static func request(_ data: Data, _ number: Int) -> (Seen, Data)? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[data.startIndex..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let length = head.first { $0.lowercased().hasPrefix("content-length:") }.flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
        guard data.distance(from: end.upperBound, to: data.endIndex) >= length, let first = head.first?.split(separator: " "), first.count > 1 else { return nil }
        let bodyEnd = data.index(end.upperBound, offsetBy: length)
        return (Seen(method: String(first[0]), path: String(first[1]), body: String(decoding: data[end.upperBound..<bodyEnd], as: UTF8.self), connection: number), Data(data[bodyEnd...]))
    }

    private func answer(_ request: Seen, _ connection: NWConnection) {
        let move: Move = lock.withLock {
            all.append(request)
            if request.method == "GET" { return warmMoves.isEmpty ? .reply(200, "{}") : warmMoves.count > 1 ? warmMoves.removeFirst() : warmMoves[0] }
            return moves.count > 1 ? moves.removeFirst() : moves[0]
        }
        func send(_ status: Int, _ text: String, length: Int? = nil, then: @escaping @Sendable () -> Void = {}) {
            let head = "HTTP/1.1 \(status) X\r\nContent-Type: application/json\r\nContent-Length: \(length ?? text.utf8.count)\r\n\r\n"
            connection.send(content: Data((head + text).utf8), completion: .contentProcessed { _ in then() })
        }
        switch move {
        case .reply(let status, let text): send(status, text)
        case .slow(let seconds, let text): queue.asyncAfter(deadline: .now() + seconds) { send(200, text) }
        case .drop: connection.forceCancel()
        case .half(let text): send(200, text, length: text.utf8.count * 2) { [queue] in queue.asyncAfter(deadline: .now() + 0.1) { connection.forceCancel() } }
        case .hang: break
        }
    }

    /// GPT 回答的样子，里面是要做的事
    static func gpt(_ actions: String) -> String {
        let text = String(decoding: try! JSONEncoder().encode(#"{"actions":[\#(actions)]}"#), as: UTF8.self)
        return #"{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":\#(text)}]}]}"#
    }
    /// 没在训练时的回答：都不是
    static let homeAnswer = #"{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"{\"do\":\"none\",\"name\":\"\"}"}]}]}"#
    /// 休息改成这么多秒
    static func rest(_ seconds: Int) -> String {
        gpt(#"{"do":"setRest","exercise":"","to":"","day":"","sets":[],"number":\#(seconds),"note":""}"#)
    }
}
