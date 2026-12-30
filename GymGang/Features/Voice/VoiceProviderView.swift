import SwiftUI

/// 我的 → 语音 → 由谁听懂：Apple 本机，或者用自己的 key 接 Claude、GPT
struct VoiceProviderView: View {
    @AppStorage(Pref.voiceProvider) private var provider = VoiceProvider.onDevice
    @AppStorage(Pref.voiceFailure) private var failure: Data?
    @State private var asking: VoiceProvider?
    @State private var sendsHome = false

    var body: some View {
        PageForm {
            Section {
                ForEach(VoiceProvider.allowed) { option in
                    ChoiceRow(isChosen: provider == option || VoiceProvider.allowed.count == 1) { choose(option) } label: {
                        Text(option.title)
                        Text(option.summary).font(.caption).foregroundStyle(.secondary)
                        if let score = option.ownScore { ScoreText(score: score) }
                    }
                }
            } footer: {
                Text(tr("把说的话转成文字始终由苹果的语音识别完成，这里选的是由谁来理解这句话的意思。「80 公斤 8 个，做完了」这种简单的话都在本机直接处理，不用等，也不花钱。"))
            }
            if provider != .onDevice, VoiceProvider.allowed.contains(provider) {
                VoiceKeySection(provider: provider).id(provider)
                if failure != nil, let last = CloudFailure.last, last.provider == provider.rawValue { FailureSection(failure: last, provider: provider) }
                VoiceModelSection(provider: provider).id(provider)
                Section(tr("会发送什么")) {
                    Text(VoiceProvider.sentContent(to: provider)).font(.subheadline)
                    Toggle(tr("没在训练时也用 \(provider.title)"), isOn: Binding { sendsHome } set: { sendsHome = $0; provider.sendsHome = $0 })
                    if let page = provider.privacyPage { Link(tr("\(provider.company) 的隐私政策"), destination: page) }
                }
            }
        }
        .onChange(of: provider, initial: true) { sendsHome = provider.sendsHome == true }
        .navigationTitle(tr("由谁听懂"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(tr("把说的话发给 \(asking?.company ?? "")？"), isPresented: Binding { asking != nil } set: { if !$0 { asking = nil } }, presenting: asking) { option in
            Button(tr("同意并使用 \(option.title)")) {
                option.hasConsent = true
                option.sendsHome = true
                VoiceProvider.current = option
            }
            Button(tr("取消"), role: .cancel) {}
        } message: { Text(VoiceProvider.sentContent(to: $0) + "\n\n" + tr("费用由 \($0.company) 从你自己的账号里收。")) }
    }

    private func choose(_ option: VoiceProvider) {
        if option == .onDevice || option.hasConsent { VoiceProvider.current = option } else { asking = option }
    }
}

extension VoiceProvider {
    var summary: String {
        switch self {
        case .onDevice: tr("默认。免费，不联网。没有 Apple 智能的手机只听得懂固定的说法，不能改长期计划")
        case .claude, .gpt: tr("听得更准，一句话能说好几件事，也能改长期计划。要联网，并填自己的 key")
        }
    }
    static func sentContent(to provider: VoiceProvider) -> String {
        tr("训练中会发送：转成文字的这句话（反问后还有上一句和问题）、正在练的训练和每组的重量次数、长期计划、全部动作的名称（包括你自己建的）、单位、杆重和星期几。没在训练时会发送：这句话、模板和训练日的名字、动作的名称。都从手机直接发给 \(provider.company)，不经过我们的服务器，按它的隐私政策处理。不会发送：录音、身体数据、姓名和账号。")
    }
    /// 以前同意过训练中的，再问没在训练时的
    static func homeQuestion(_ provider: VoiceProvider) -> String {
        tr("要让 \(provider.title) 来听这句吗？\(provider.title) 已经接好了，只是没在训练时还没用过，先问你一次。会把这句话、模板和训练日的名字、动作名单直接发给 \(provider.company)，不发录音和身体数据。以后没在训练时听不懂的话也这样，可以在「由谁听懂」里关掉。")
    }
}

/// 上一次为什么没问成。之后问成了也留着，写明是之前的
private struct FailureSection: View {
    let failure: CloudFailure
    let provider: VoiceProvider
    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 3) {
                Text(failure.reason.message(provider))
                Text(failure.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                Text(failure.detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("voiceFailure")
        } header: {
            Text(failure.isOver ? tr("之前没成功的一次") : tr("上一次没成功"))
        } footer: {
            Text(failure.isOver ? tr("之后已经连上了。只记原因，不记说了什么，也不上传。") : tr("只记原因，不记说了什么，也不上传。"))
        }
    }
}

/// 一行单选，整行都能点
private struct ChoiceRow<Label: View>: View {
    let isChosen: Bool
    let action: () -> Void
    @ViewBuilder let label: Label
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) { label }
                Spacer(minLength: 0)
                Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor).opacity(isChosen ? 1 : 0).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

private struct ScoreText: View {
    let score: VoiceScore?
    var body: some View {
        Group {
            if let score {
                Text(tr("测试 \(VoiceScore.sentences) 句，全对 \(score.right) 句，改错 \(score.wrong) 句"))
                Text(tr("约 \(score.seconds.formatted(.number.precision(.fractionLength(1)))) 秒 · \(cost(score.dollars))"))
            } else { Text(tr("未测试")) }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
    }
    private func cost(_ dollars: Double) -> String {
        dollars == 0 ? tr("免费") : dollars < 0.01 ? tr("说 30 句不到 $0.01") : tr("说 30 句约 $\(dollars.formatted(.number.precision(.fractionLength(2))))")
    }
}

private struct VoiceModelSection: View {
    let provider: VoiceProvider
    @State private var chosen: VoiceModel?

    var body: some View {
        Section {
            ForEach(provider.models) { model in
                ChoiceRow(isChosen: chosen == model) {
                    provider.model = model
                    chosen = model
                } label: {
                    Text(model.name) + Text(model == provider.models.first ? "  " + tr("默认") : "").font(.caption).foregroundStyle(.secondary)
                    ScoreText(score: model.score)
                }
            }
        } header: {
            Text(tr("型号"))
        } footer: {
            Text(tr("用同样的 \(VoiceScore.sentences) 句中英文测试句比较。句子由 AI 编写，不是真人录音，每个型号只测了一遍，只能看个大概。没有全对的，有的是改错，有的是反问或没听懂；反问和没听懂不会改动记录。时间是说完后等多久，费用按测试时的价格估算。"))
        }
        .onAppear { chosen = provider.model }
    }
}

/// 填 key、测试、删除
private struct VoiceKeySection: View {
    let provider: VoiceProvider
    private enum Check: Equatable { case none, running, passed, failed(String) }
    @State private var isSaved = false
    @State private var draft = ""
    @State private var check = Check.none
    @State private var isDeleting = false

    var body: some View {
        Section {
            if isSaved {
                LabeledContent(tr("API key"), value: tr("已保存"))
                Button(action: test) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(tr("测试"))
                            cost
                        }
                        Spacer()
                        if check == .running { ProgressView() }
                    }
                }
                .disabled(check == .running)
                .accessibilityLabel(tr("测试"))
                .accessibilityHint(costText)
                Button(tr("删除 key"), role: .destructive) { isDeleting = true }
                    .confirmationDialog(tr("删除这台手机上的 \(provider.title) key？"), isPresented: $isDeleting, titleVisibility: .visible) {
                        Button(tr("删除 key"), role: .destructive, action: delete)
                    } message: { Text(tr("之后改由本机判断。\(provider.company) 网站上的 key 不受影响。")) }
            } else {
                SecureField(tr("粘贴 \(provider.title) 的 API key"), text: $draft)
                    .textContentType(.oneTimeCode)   // 不让系统提示存成网站密码
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit(save)
                Button(action: save) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tr("保存并测试"))
                        cost
                    }
                }
                .disabled(cleaned.isEmpty)
                .accessibilityLabel(tr("保存并测试"))
                .accessibilityHint(costText)
            }
            if let page = provider.keyPage { Link(tr("到 \(provider.company) 网站申请 key"), destination: page) }
        } header: {
            Text(tr("API key"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                switch check {
                case .passed: Label(tr("可以用"), systemImage: "checkmark.circle.fill").foregroundStyle(Color.good)
                case .failed(let reason): Label(reason, systemImage: "exclamationmark.circle.fill").foregroundStyle(Color.bad)
                default:
                    if !isSaved { Text(tr("还没填 key，现在仍由本机判断。")) }
                }
                Text(tr("key 只存在这台手机的钥匙串里，不进备份，也不同步。连不上时会自动改由本机判断，并告诉你。"))
            }
        }
        .onAppear { isSaved = provider.key.read() != nil }
    }

    private var costText: String { tr("会真的问一句很短的话，花不到 1 美分") }
    private var cost: some View { Text(costText).font(.caption).foregroundStyle(.secondary) }

    private var cleaned: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard !cleaned.isEmpty else { return }
        guard provider.key.write(cleaned) else { return check = .failed(tr("没能存进钥匙串")) }
        draft = ""
        isSaved = true
        test()
    }

    private func test() {
        guard let api = CloudAPI.current() else { return }
        check = .running
        Task {
            do {
                try await api.check()
                check = .passed
                UserDefaults.standard.removeObject(forKey: Pref.voiceProblem)
            } catch {
                let reason = (error as? CloudError ?? .badAnswer).message(provider)
                check = .failed(reason)
                UserDefaults.standard.set(reason, forKey: Pref.voiceProblem)
            }
        }
    }

    private func delete() {
        provider.key.delete()
        isSaved = false
        check = .none
        CloudFailure.last = nil
        UserDefaults.standard.removeObject(forKey: Pref.voiceProblem)
    }
}
