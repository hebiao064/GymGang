import AuthenticationServices
import SwiftUI

/// 「我的」里的入口
struct AccountRow: View {
    private let store = AccountStore.shared

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.footnote).foregroundStyle(isFailed ? Color.onTrained : .onBrand).frame(width: 28, height: 28).background(isFailed ? Color.trained : .brand, in: .rect(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("账号与同步"))
                Text(store.statusText).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: 32)
    }
    private var isFailed: Bool { if case .failed = store.phase { true } else { false } }
    private var icon: String { isFailed ? "exclamationmark.icloud.fill" : store.profile == nil ? "icloud.fill" : "checkmark.icloud.fill" }
}

extension AccountStore {
    var statusText: String {
        switch phase {
        case .syncing: return tr("正在同步…")
        case .failed(let text): return text
        case .idle:
            guard profile != nil else { return tr("登录后自动备份，换手机不丢数据") }
            guard let lastSyncedAt else { return tr("还没有同步过") }
            return Date().timeIntervalSince(lastSyncedAt) < 60 ? tr("已同步，刚刚") : tr("上次同步：\(lastSyncedAt.formatted(.relative(presentation: .named).locale(.app)))")
        }
    }
}

struct AccountView: View {
    private enum Confirm: Identifiable {
        case signOut, signOutEverywhere, delete, turnOff(SyncKind), unlink(String)
        var id: String { "\(self)" }
    }

    @Environment(\.colorScheme) private var scheme
    /// 商店地区变了，这一页跟着变。没用到的不会触发刷新，所以在 body 里读一下
    @AppStorage(StoreRegion.key) private var region = ""
    @State private var busy: String?
    @State private var failure: String?
    @State private var confirm: Confirm?
    private let store = AccountStore.shared

    var body: some View {
        let _ = region
        PageForm {
            if let profile = store.profile { signedIn(profile) } else { signedOut }
        }
        .navigationTitle(tr("账号与同步"))
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy != nil)
        .overlay { if let busy { BusyPanel(text: busy) } }
        .alert(tr("没有完成"), isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) {
            Button(tr("好"), role: .cancel) {}
        } message: { Text(failure ?? "") }
        .alert(tr("合并这台手机上的数据？"), isPresented: Binding { store.awaitingMerge != nil } set: { _ in }) {
            Button(tr("合并")) { run(tr("正在登录")) { try await store.resolveMerge(true) } }
            Button(tr("取消登录"), role: .cancel) { run(tr("正在取消")) { try await store.resolveMerge(false) } }
        } message: { Text(tr("这台手机上的记录之前属于另一个账号。继续登录会把它们一起存进现在这个账号。")) }
        .confirmationDialog(title, isPresented: Binding { confirm != nil } set: { if !$0 { confirm = nil } }, titleVisibility: .visible, presenting: confirm) { item in
            Button(action(item), role: .destructive) { perform(item) }
        } message: { Text(message($0)) }
    }

    // MARK: 没登录

    @ViewBuilder private var signedOut: some View {
        Section {
            VStack(spacing: 10) {
                Image(systemName: "icloud.and.arrow.up").font(.system(size: 40)).foregroundStyle(Color.accentColor).accessibilityHidden(true)
                Text(tr("把训练记录存到云端")).font(.title3.bold())
                Text(tr("登录后自动备份，换手机、多台设备都能接着练。不登录也能继续使用全部训练功能。"))
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            if case .failed(let text) = store.phase { Label(text, systemImage: "exclamationmark.triangle").font(.subheadline) }
        }
        Section {
            providers { credential in try await store.signIn(credential) }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("登录后会上传训练、动作、模板、计划、身体数据和设置。进度照片默认不上传，登录后可以自己打开。从「Apple 健康」读取的数据不会上传。"))
                legal
            }
        }
    }

    @ViewBuilder private var legal: some View {
        let links = [(tr("隐私政策"), AccountConfig.privacyPolicy), (tr("用户协议"), AccountConfig.terms)].compactMap { title, link in link.map { (title, $0) } }
        if !links.isEmpty {
            if store.profile == nil { Text(tr("登录就表示你同意用户协议和隐私政策。")) }
            HStack(spacing: 16) { ForEach(links, id: \.0) { Link($0.0, destination: $0.1).font(.footnote) } }
        }
    }

    /// 登录按钮。except 里的已经绑定过
    @ViewBuilder private func providers(except: [String] = [], _ use: @escaping (AccountAPI.Credential) async throws -> Void) -> some View {
        Group {
            if !except.contains("apple"), AccountConfig.allowsApple {
                AppleButton(dark: scheme == .dark, isLinking: !except.isEmpty) { run(tr("正在登录")) { try await use(AppleSignIn.credential(nonce: store.challenge())) } }
                    .frame(height: 50).id(scheme)
            }
            if !except.contains("google"), AccountConfig.allowsGoogle {
                Button { run(tr("正在登录")) { try await use(GoogleSignIn.credential(nonce: store.challenge())) } } label: {
                    HStack(spacing: 10) {
                        Image("GoogleG").resizable().frame(width: 20, height: 20)
                        Text(except.isEmpty ? tr("通过 Google 登录") : tr("绑定 Google")).font(.system(size: 19, weight: .medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(scheme == .dark ? Color(white: 0.89) : Color(white: 0.12))
                    .background(scheme == .dark ? Color(white: 0.075) : .white, in: .capsule)
                    .overlay { Capsule().strokeBorder(Color(white: scheme == .dark ? 0.56 : 0.45)) }
                }
                .buttonStyle(.plain)
            }
            #if DEBUG
            if AccountConfig.allowsDevLogin, !except.contains("dev") {
                Button(tr("开发登录（仅调试版）")) { run(tr("正在登录")) { try await use(.init(provider: "dev", fields: ["name": "tester"])) } }.frame(maxWidth: .infinity)
            }
            #endif
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
    }

    // MARK: 已登录

    @ViewBuilder private func signedIn(_ profile: AccountProfile) -> some View {
        Section {
            LabeledContent(tr("状态")) { Text(store.statusText).multilineTextAlignment(.trailing) }
            LabeledContent(tr("已用云端空间"), value: Int64(profile.bytes).formatted(.byteCount(style: .file)))
            Button(tr("立即同步"), systemImage: "arrow.triangle.2.circlepath") { store.sync() }.disabled(store.phase == .syncing)
        } header: {
            Text(tr("同步"))
        } footer: {
            Text(tr("打开 App、改动记录后都会自动同步，没网时等联网后补传。正在进行的训练大约每分钟备份一次。视频分析只保存在本机。"))
        }

        Section {
            toggle(tr("进度照片"), .photo, profile)
        } header: {
            Text(tr("由你决定是否上传"))
        } footer: {
            Text(tr("照片比较私密，打开后才会上传。关闭后云端的会立即删除，手机上的不受影响。"))
        }

        Section(tr("登录方式")) {
            ForEach(profile.identities, id: \.provider) { identity in
                LabeledContent(name(identity.provider)) { Text(identity.email ?? tr("已绑定")).lineLimit(1).truncationMode(.middle) }
                    .swipeActions { if profile.identities.count > 1 { Button(tr("解绑"), role: .destructive) { confirm = .unlink(identity.provider) } } }
            }
            providers(except: profile.identities.map(\.provider) + ["dev"]) { credential in try await store.link(credential) }
        }

        Section {
            Button(tr("退出登录")) { confirm = .signOut }
            if profile.sessions > 1 { Button(tr("退出所有设备")) { confirm = .signOutEverywhere } }
        }
        Section {
            Button(tr("注销账号"), role: .destructive) { confirm = .delete }
        } footer: { legal }
    }

    private func toggle(_ title: String, _ kind: SyncKind, _ profile: AccountProfile) -> some View {
        Toggle(title, isOn: Binding { profile.optional.contains(kind.rawValue) } set: { isOn in
            if isOn { run(tr("正在打开")) { try await store.setOptional(kind, true) } } else { confirm = .turnOff(kind) }
        })
    }
    private func name(_ provider: String) -> String { ["apple": "Apple", "google": "Google"][provider] ?? tr("开发登录") }

    // MARK: 确认

    private var title: String {
        switch confirm {
        case .delete: tr("注销账号？")
        case .turnOff: tr("停止上传并删除云端内容？")
        case .unlink(let provider): tr("解绑 \(name(provider))？")
        case .signOutEverywhere: tr("退出所有设备？")
        default: tr("退出登录？")
        }
    }
    private func action(_ item: Confirm) -> String {
        switch item {
        case .signOut, .signOutEverywhere: tr("退出")
        case .delete: tr("永久删除云端数据")
        case .turnOff: tr("停止并删除")
        case .unlink: tr("解绑")
        }
    }
    private func message(_ item: Confirm) -> String {
        switch item {
        case .signOut: tr("手机上的记录会保留，之后的改动不再上传。") + onlyGoogle
        case .signOutEverywhere: tr("包括这台在内，所有设备都需要重新登录。手机上的记录会保留。") + onlyGoogle
        case .delete: tr("账号和云端的全部数据会立即删除，无法恢复。这台手机上的记录会保留。") + (store.profile?.needsApple == true ? tr("需要再用 Apple 确认一次身份。") : "")
        case .turnOff: tr("手机上的内容不受影响。")
        case .unlink(let provider): tr("以后不能再用这个 \(name(provider)) 账号登录。")
        }
    }
    /// 换到不能用 Google 登录的地区以后，退出了就登不回来
    private var onlyGoogle: String {
        guard !StoreRegion.allowsGoogle, store.profile?.identities.map(\.provider) == ["google"] else { return "" }
        return tr("你现在的 App Store 地区不能用 Google 登录，退出前请先绑定 Apple，不然登录不回来。")
    }
    private func perform(_ item: Confirm) {
        switch item {
        case .signOut: run(tr("正在退出")) { try await store.signOut(everywhere: false) }
        case .signOutEverywhere: run(tr("正在退出")) { try await store.signOut(everywhere: true) }
        case .delete: run(tr("正在注销")) { try await store.deleteAccount() }
        case .turnOff(let kind): run(tr("正在关闭")) { try await store.setOptional(kind, false) }
        case .unlink(let provider): run(tr("正在解绑")) { try await store.unlink(provider) }
        }
    }

    private func run(_ title: String, _ work: @escaping () async throws -> Void) {
        busy = title
        Task {
            // 用户自己取消的不提示
            do { try await work() } catch is CancellationError {} catch { failure = error.localizedDescription }
            busy = nil
        }
    }
}

/// 系统的 Apple 登录按钮。SwiftUI 版不能先向服务器取随机数再弹出，所以包一层
private struct AppleButton: UIViewRepresentable {
    let dark: Bool, isLinking: Bool
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
        let button = ASAuthorizationAppleIDButton(type: isLinking ? .continue : .signIn, style: dark ? .white : .black)
        button.cornerRadius = 25
        button.addTarget(context.coordinator, action: #selector(Coordinator.tap), for: .touchUpInside)
        return button
    }
    func updateUIView(_ button: ASAuthorizationAppleIDButton, context: Context) { context.coordinator.action = action }

    final class Coordinator: NSObject {
        var action: () -> Void = {}
        @objc func tap() { action() }
    }
}
