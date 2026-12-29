import Foundation

/// 没在训练时，规则和读音都定不下来，就让模型从现有的里面挑一个。挑的是不是真有，由 HomeMenu.check 核对
struct HomePick: Decodable, Equatable {
    enum Kind: String, Decodable, CaseIterable { case start, last, best, open, none }
    var kind: Kind
    var name = ""

    private enum CodingKeys: String, CodingKey { case kind = "do", name }
}

/// 发给云端模型的一次请求：说明、内容、回答要写成什么样
struct CloudRequest {
    /// 每次都一样，放在前面才能走缓存
    var system: String
    var user: String
    var schema: String
    var name: String
}

/// 没在训练时发给云端的全部内容：这句话、模板和训练日的名字、动作名单、几个页面的名字。和训练中用的 CloudPrompt 各写各的
@MainActor
enum HomePrompt {
    static func request(_ text: String, _ menu: HomeMenu) -> CloudRequest {
        let names = menu.names.isEmpty ? "没有" : menu.names.joined(separator: "\n")   // l10n: 给模型看的
        return CloudRequest(
            system: rules + "\n\n" + CloudPrompt.catalog(menu.interpreter.library),
            user: "模板和训练日：\n\(names)\n\n页面：\(VoiceHome.pages.map(\.name).joined(separator: "、"))\n\n用户说：\(text.prefix(300))",   // l10n: 给模型看的
            schema: schema, name: "pick")
    }

    // l10n: 给模型看的，不是界面文字
    private static let rules = #"""
        你是健身 App 的语音助手。用户现在没在训练，说了一句话，由语音识别转成文字，可能有错字、同音字、少字或多字。从现有的东西里挑出用户要的那一个。

        do 只能是：
        - start：现在就要练。name 填模板或训练日的名字、动作清单里「=」前面的名字；没说练什么，或者要自由训练，填 自由训练。
        - last：问某个动作上次的成绩。name 填动作名。
        - best：问某个动作最好的成绩。name 填动作名。
        - open：要看某一页。name 填页面的名字。
        - none：其他情况，name 填空字符串。

        规则：
        - name 必须一字不差地抄自给出的名字，不能自己编，也不能翻译。
        - 听错的字按读音来猜：「连背」是「练背」。说的是身体部位时，挑名字里写着这个部位的模板。
        - 聊天、抱怨、说身体不舒服、说昨天或明天的事、说不想练的，都填 none。
        - 有两个以上都说得通，或者没把握，填 none。
        """#   // l10n: 给模型看的

    private static let schema = #"{"type":"object","properties":{"do":{"type":"string","enum":["# + HomePick.Kind.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ",") + #"]},"name":{"type":"string"}},"required":["do","name"],"additionalProperties":false}"#
}

extension HomeMenu {
    /// 模型挑的要真有才算。要开始训练的一律再问一句；问成绩、看页面做错了也没关系，直接做
    func check(_ pick: HomePick) -> HomeReading? {
        let key = pick.name.lowercased()
        func exercise() -> Exercise? { interpreter.library.first { $0.name.lowercased() == key || $0.displayName.lowercased() == key } }
        switch pick.kind {
        case .none: return nil
        case .start:
            if let choice = choice(named: pick.name) { return .ask([choice]) }
            return exercise().map { .ask([.init(name: $0.displayName, command: .start(.exercise($0)))]) }
        case .last, .best: return exercise().map { .sure(.answer(VoiceActionRunner.history($0, best: pick.kind == .best))) }
        case .open: return VoiceHome.pages.first { $0.name.lowercased() == key }.map { .sure(.open($0.tab, $0.route)) }
        }
    }
}
