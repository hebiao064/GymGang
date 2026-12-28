import AVFoundation
import SwiftUI
import VisionKit

/// 一个人的朋友圈，按日期排；也用来看自己的
struct MomentPersonView: View {
    @Environment(\.dismiss) private var dismiss
    let person: MomentPerson
    let open: (MomentRoute) -> Void
    @State private var page: AccountAPI.PersonPage?
    @State private var ids: [String] = []
    @State private var next: Int?
    @State private var isLoading = false
    @State private var error: AccountError?
    @State private var isPastCover = false
    @State private var isBusy = false
    @State private var reporting: MomentReport?
    @State private var isMuting = false
    private var store: MomentStore { .shared }
    private var isMe: Bool { person.id == store.me?.profile.id }
    private var shown: MomentPerson { page?.person ?? person }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                MomentCover(person: shown)
                buttons.padding(.horizontal, 20).padding(.top, 38).padding(.bottom, 10)
                if let error, ids.isEmpty { Text(error.localizedDescription).foregroundStyle(Color.ink2).padding(20) }
                let list = ids.compactMap { store.posts[$0] }
                ForEach(Array(list.enumerated()), id: \.element.id) { index, post in
                    row(post, isFirstOfDay: index == 0 || !Calendar.current.isDate(list[index - 1].date, inSameDayAs: post.date)).onAppear { if index == list.count - 1 { Task { await more() } } }
                }
                if isLoading { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 26) } else if page != nil, next == nil { Text(footer(isEmpty: list.isEmpty)).font(.subheadline).foregroundStyle(Color.ink2).padding(.leading, list.isEmpty ? 20 : 94).padding(.top, 26) }
            }
            .padding(.bottom, 30)
        }
        .ignoresSafeArea(edges: .top)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 190 } action: { _, past in withAnimation(.easeOut(duration: 0.15)) { isPastCover = past } }
        .pageBackground()
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .top) {
            HStack(spacing: 0) {
                Button { dismiss() } label: { Image(systemName: "chevron.left").font(.title3.weight(.semibold)).foregroundStyle(isPastCover ? Color.ink : .white).frame(width: 48, height: 48).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel(tr("返回"))
                Spacer()
                if isPastCover { Text(shown.shownName).font(.headline).padding(.trailing, 48); Spacer() }
            }
            .padding(.leading, 6)
            .frame(minHeight: 52)
            .background { if isPastCover { Color.page.ignoresSafeArea(edges: .top) } }
        }
        .momentReport($reporting)
        .confirmationDialog(tr("不看\(shown.shownName)的朋友圈？"), isPresented: $isMuting, titleVisibility: .visible) {
            Button(tr("不看 TA")) { update { $0.mutes = true } }
            Button(tr("加入黑名单"), role: .destructive) { update { $0.blocked = true } }
            Button(tr("取消"), role: .cancel) {}
        } message: { Text(tr("加入黑名单后，你们互相看不到对方的任何内容。")) }
        .task { await load() }
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: 8) {
            if let page, !isMe {
                if page.settings.blocked { Button(tr("移出黑名单")) { update { $0.blocked = false } } } else {
                    switch page.person.relation {
                    case .me: EmptyView()
                    case .friend: Button(tr("朋友权限")) { open(.permissions(page.person)) }
                    case .none: Button(tr("加朋友")) { act(.request) }
                    case .sent: Button(tr("已发送")) {}.disabled(true)
                    case .received: Button(tr("接受")) { act(.accept) }.buttonStyle(.pill(on: true))
                    }
                    if page.person.relation != .friend {
                        if page.settings.mutes { Button(tr("恢复看 TA")) { update { $0.mutes = false } } } else { Button(tr("不看 TA")) { isMuting = true } }
                        Button(tr("举报")) { reporting = .init(target: .person(page.person.id)) }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .buttonStyle(.pill)
        .disabled(isBusy)
        .frame(minHeight: isMe ? 0 : 44)
    }

    private func row(_ post: MomentPost, isFirstOfDay: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            day(post.date).opacity(isFirstOfDay ? 1 : 0).accessibilityHidden(!isFirstOfDay).frame(width: 74, alignment: .leading)
            MomentContent(post: post, isCompact: true) { _ in open(.post(post.id)) }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .contentShape(.rect)
        .onTapGesture { open(.post(post.id)) }
        .accessibilityAction { open(.post(post.id)) }
    }
    private func day(_ date: Date) -> some View {
        let calendar = Calendar.current
        return Group {
            if calendar.isDateInToday(date) { Text(tr("今天")) } else if calendar.isDateInYesterday(date) { Text(tr("昨天")) } else {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(String(format: "%02d", calendar.component(.day, from: date)))
                    Text(date.formatted(.dateTime.month(.abbreviated).locale(.app))).font(.caption.weight(.medium))
                }
            }
        }
        .font(.title2.bold())
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    private func footer(isEmpty: Bool) -> String {
        if isMe { return isEmpty ? tr("还没有发过。练完就会出现在这里。") : tr("没有更多了") }
        if page?.settings.blocked == true { return tr("已在黑名单里") }
        if page?.person.relation != .friend { return isEmpty ? tr("还没有发到广场的内容") : tr("只展示发到广场的") }
        return isEmpty ? tr("暂时没有内容") : tr("没有更多了")
    }

    private func load() async {
        guard let api = AccountStore.shared.signedIn, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            async let loaded = api.person(person.id)
            async let first = api.posts(of: person.id, before: nil)
            let (info, posts) = try await (loaded, first)
            store.keep(posts.posts)
            (page, ids, next, error) = (info, posts.posts.map(\.id), posts.next, nil)
        } catch { if !Task.isCancelled { self.error = error as? AccountError ?? .server } }
    }
    private func more() async {
        guard let api = AccountStore.shared.signedIn, let before = next, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        guard let posts = try? await api.posts(of: person.id, before: before) else { return }
        store.keep(posts.posts)
        ids += posts.posts.map(\.id).filter { !ids.contains($0) }
        next = posts.next
    }
    private func act(_ action: AccountAPI.FriendAction) {
        isBusy = true
        Task {
            if let relation = await store.friend(person.id, action) { page?.person.relation = relation }
            isBusy = false
            if action == .accept { await load() }
        }
    }
    private func update(_ change: (inout MomentSettings) -> Void) {
        guard var settings = page?.settings else { return }
        change(&settings)
        isBusy = true
        Task {
            if let saved = await store.setPerson(person.id, settings) {
                page?.settings = saved
                if saved.blocked { ids = [] }
            }
            isBusy = false
            await load()
        }
    }
}

/// 「朋友权限」
struct MomentPermissionsView: View {
    @Environment(\.dismiss) private var dismiss
    let person: MomentPerson
    @State private var settings: MomentSettings?
    @State private var confirm: Confirm?
    private enum Confirm: String, Identifiable { case block, remove; var id: String { rawValue } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    Avatar(person: person, size: 56)
                    Text(person.shownName).font(.title3.weight(.semibold))
                }
                .padding(.vertical, 14)
                if let settings {
                    toggle(tr("不让 TA 看我的朋友圈"), settings.hidesMine) { $0.hidesMine = $1 }
                    Text(tr("发到广场的，TA 还是能看到。想完全看不到，请加入黑名单。")).font(.footnote).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
                    toggle(tr("不看 TA 的朋友圈"), settings.mutes) { $0.mutes = $1 }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Button(tr("加入黑名单")) { confirm = .block }.frame(minHeight: 58)
                    Button(tr("删除朋友")) { confirm = .remove }.frame(minHeight: 58)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.danger)
                .padding(.top, 14)
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .pageBackground()
        .navigationTitle(tr("朋友权限"))
        .navigationBarTitleDisplayMode(.inline)
        .task { settings = (try? await AccountStore.shared.signedIn?.person(person.id))?.settings ?? settings }
        .confirmationDialog(confirm == .block ? tr("把\(person.shownName)加入黑名单？") : tr("删除朋友\(person.shownName)？"), isPresented: Binding { confirm != nil } set: { if !$0 { confirm = nil } }, titleVisibility: .visible, presenting: confirm) { item in
            Button(item == .block ? tr("加入黑名单") : tr("删除朋友"), role: .destructive) { run(item) }
            Button(tr("取消"), role: .cancel) {}
        } message: { Text($0 == .block ? tr("加入黑名单后，你们互相看不到对方的任何内容。") : tr("你们会互相看不到对方只给朋友看的内容。")) }
    }

    private func toggle(_ title: String, _ value: Bool, _ change: @escaping (inout MomentSettings, Bool) -> Void) -> some View {
        Toggle(title, isOn: Binding { value } set: { on in
            guard let old = settings else { return }
            var new = old
            change(&new, on)
            settings = new
            Task { settings = await MomentStore.shared.setPerson(person.id, new) ?? old }
        })
        .tint(Color.brand)
        .frame(minHeight: 58)
    }
    private func run(_ item: Confirm) {
        Task {
            let done = item == .block ? await MomentStore.shared.setPerson(person.id, .init(blocked: true)) != nil : await MomentStore.shared.friend(person.id, .remove) != nil
            if done { dismiss() }
        }
    }
}

/// 「朋友」：我的二维码、扫一扫、新的朋友和全部朋友
struct MomentFriendsView: View {
    let open: (MomentRoute) -> Void
    @State private var list: AccountAPI.FriendList?
    @State private var saved = FriendsCache.saved
    @State private var error: AccountError?
    @State private var scanning = false
    @State private var busy: String?
    private var store: MomentStore { .shared }
    private var link: URL? { store.me.flatMap { me in AccountConfig.server?.appending(path: "u/\(me.profile.code)") } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 10) {
                    Group {
                        if let link, let code = QRCode.image(link.absoluteString) { Image(uiImage: code).interpolation(.none).resizable().accessibilityLabel(tr("我的二维码")) } else { Color.fill }
                    }
                    .frame(width: 150, height: 150)
                    .padding(18)
                    .background(.white, in: .rect(cornerRadius: 26))
                    .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(Color.hairline, lineWidth: 1.5) }
                    Text(tr("让朋友扫一扫")).font(.subheadline).foregroundStyle(Color.ink2)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 14)
                HStack(spacing: 10) {
                    Button(tr("扫一扫")) { scanning = true }
                    if let link { ShareLink(item: link, message: Text(tr("加我为朋友，一起练。"))) { Text(tr("发邀请链接")) } } else { Button(tr("发邀请链接")) {}.disabled(true) }
                }
                .buttonStyle(MainButtonStyle(isQuiet: true, height: 48))
                .padding(.top, 16)
                if let error { Text(error.localizedDescription).font(.subheadline).foregroundStyle(Color.ink2).padding(.top, 16) }
                if let requests = list?.requests, !requests.isEmpty {
                    SmallHeader(tr("新的朋友"))
                    ForEach(requests) { request in
                        HStack(spacing: 8) {
                            Button { open(.person(request.person)) } label: { PlainRow(title: request.person.shownName, detail: tr("请求加你为朋友"), height: 64) { Avatar(person: request.person) } }.buttonStyle(.plain)
                            Button(tr("接受")) { accept(request.person) }.buttonStyle(MainButtonStyle(height: 44)).frame(width: 80).disabled(busy != nil)
                        }
                        .contextMenu { Button(tr("不接受"), systemImage: "xmark", role: .destructive) { Task { _ = await store.friend(request.id, .remove); await load() } } }
                    }
                }
                let friends = list?.friends ?? saved
                if !friends.isEmpty {
                    SmallHeader(tr("全部朋友"))
                    ForEach(friends) { friend in Button { open(.person(friend.person)) } label: { PlainRow(title: friend.person.shownName, height: 64) { Avatar(person: friend.person) } }.buttonStyle(.plain) }
                }
                if let blocked = list?.blocked, !blocked.isEmpty {
                    SmallHeader(tr("黑名单"))
                    ForEach(blocked) { person in Button { open(.person(person)) } label: { PlainRow(title: person.shownName, height: 64) { Avatar(person: person) } }.buttonStyle(.plain) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .pageBackground()
        .navigationTitle(tr("朋友"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .fullScreenCover(isPresented: $scanning) {
            FriendScanner { code in
                scanning = false
                open(.invite(code))
            }
        }
    }

    private func load() async {
        guard let api = AccountStore.shared.signedIn else { return }
        if store.me == nil { await store.loadMe() }
        do {
            let loaded = try await api.friends()
            (list, error) = (loaded, nil)
            FriendsCache.save(loaded.friends)
        } catch { if !Task.isCancelled { self.error = error as? AccountError ?? .server } }
    }
    private func accept(_ person: MomentPerson) {
        busy = person.id
        Task {
            _ = await store.friend(person.id, .accept)
            await load()
            busy = nil
        }
    }
}

/// 从二维码或邀请链接进来，先看清是谁再加
struct MomentInviteView: View {
    let code: String
    let open: (MomentRoute) -> Void
    @State private var person: MomentPerson?
    @State private var error: AccountError?
    @State private var isBusy = false

    var body: some View {
        VStack(spacing: 16) {
            if let person {
                Avatar(person: person, size: 88).padding(.top, 60)
                Text(person.shownName).font(.title2.bold())
                Spacer()
                Group {
                    switch person.relation {
                    case .me: Text(tr("这是你自己的二维码")).foregroundStyle(Color.ink2)
                    case .friend: Button(tr("看 TA 的朋友圈")) { open(.person(person)) }.buttonStyle(.main)
                    case .sent: Text(tr("已发送，等对方同意。")).foregroundStyle(Color.ink2)
                    case .received: Button(tr("接受")) { act(.accept) }.buttonStyle(.main)
                    case .none: Button(tr("加朋友")) { act(.request) }.buttonStyle(.main)
                    }
                }
                .disabled(isBusy)
                .padding(.bottom, 24)
            } else if let error { ContentUnavailableView(error.code == "not_found" ? tr("这个二维码已经失效") : error.localizedDescription, systemImage: "qrcode") } else { ProgressView().padding(.top, 80); Spacer() }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageBackground()
        .navigationTitle(tr("加朋友"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { person = try await AccountStore.shared.signedIn?.person(code: code) } catch { self.error = error as? AccountError ?? .server }
        }
    }
    private func act(_ action: AccountAPI.FriendAction) {
        guard let id = person?.id else { return }
        isBusy = true
        Task {
            if let relation = await MomentStore.shared.friend(id, action) { person?.relation = relation }
            isBusy = false
        }
    }
}

/// 扫朋友的二维码
private struct FriendScanner: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let onCode: (String) -> Void
    private enum Camera { case waiting, ready, denied, unsupported }
    @State private var camera = Camera.waiting

    var body: some View {
        NavigationStack {
            Group {
                switch camera {
                case .waiting: Color.black
                case .ready: QRScanner(onText: { text in Self.code(in: text).map(onCode) != nil }).ignoresSafeArea()
                case .denied:
                    ContentUnavailableView {
                        Label(tr("没有相机权限"), systemImage: "camera")
                    } description: { Text(tr("在系统设置里允许使用相机，才能扫二维码。")) } actions: { Button(tr("去设置")) { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }.buttonStyle(.pill(on: true)) }
                case .unsupported: ContentUnavailableView(tr("这台设备不能扫码"), systemImage: "camera", description: Text(tr("可以请朋友发邀请链接给你。")))
                }
            }
            .navigationTitle(tr("扫一扫"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("关闭")) { dismiss() } } }
        }
        .task {
            guard DataScannerViewController.isSupported else { camera = .unsupported; return }
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            camera = granted ? DataScannerViewController.isAvailable ? .ready : .unsupported : .denied
        }
    }

    /// 只认本 App 的链接：https://服务器/u/<码> 或 gymgang://friend/<码>
    static func code(in text: String) -> String? {
        guard let url = URL(string: text) else { return nil }
        let isOurs = url.scheme == "gymgang" && url.host == "friend" || url.host == AccountConfig.server?.host && url.pathComponents.dropLast().last == "u"
        let code = url.lastPathComponent
        return isOurs && code.range(of: "^[A-Za-z0-9_-]{4,64}$", options: .regularExpression) != nil ? code : nil
    }
}

private struct QRScanner: UIViewControllerRepresentable {
    /// 认得就返回 true，之后不再扫
    let onText: (String) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(onText) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }
    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) { if !scanner.isScanning { try? scanner.startScanning() } }
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) { scanner.stopScanning() }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onText: (String) -> Bool
        private var isDone = false
        init(_ onText: @escaping (String) -> Bool) { self.onText = onText }
        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in addedItems {
                guard !isDone, let text = code.payloadStringValue, onText(text) else { continue }
                isDone = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
    }
}

/// 「新消息」：谁赞了、评论了、加你
struct MomentNoticesView: View {
    let open: (MomentRoute) -> Void
    @State private var notices: [MomentNotice] = []
    @State private var next: Int?
    @State private var isLoading = true
    @State private var error: AccountError?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let error, notices.isEmpty { Text(error.localizedDescription).foregroundStyle(Color.ink2).padding(20) } else if !isLoading, notices.isEmpty { Text(tr("还没有消息")).foregroundStyle(Color.ink2).padding(20) }
                ForEach(notices) { notice in row(notice).onAppear { if notice.id == notices.last?.id { Task { await load(before: next) } } } }
                if isLoading { ProgressView().frame(maxWidth: .infinity).padding(24) }
            }
        }
        .pageBackground()
        .navigationTitle(tr("消息"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load(before: nil) }
        .task { await load(before: nil) }
    }

    private func row(_ notice: MomentNotice) -> some View {
        Button { open(notice.post.map { .post($0.id) } ?? .person(notice.person)) } label: {
            HStack(alignment: .top, spacing: 12) {
                Avatar(person: notice.person)
                VStack(alignment: .leading, spacing: 2) {
                    Text(notice.person.shownName).fontWeight(.semibold).foregroundStyle(Color.link)
                    if notice.kind == .like { Image(systemName: "heart").foregroundStyle(Color.link).accessibilityLabel(tr("赞了你")) } else { Text(text(notice)).foregroundStyle(Color.ink).multilineTextAlignment(.leading) }
                    Text(momentAgo(Date(ms: notice.at))).font(.footnote).foregroundStyle(Color.ink2)
                }
                Spacer(minLength: 0)
                if let post = notice.post { thumb(post) }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(notice.isRead ? Color.clear : Color.fill2)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
    private func text(_ notice: MomentNotice) -> String {
        switch notice.kind {
        case .like: ""
        case .comment: notice.text
        case .reply: tr("回复你：\(notice.text)")
        case .mention: tr("提醒你看")
        case .request: tr("请求加你为朋友")
        case .accept: tr("同意加你为朋友")
        }
    }
    @ViewBuilder private func thumb(_ post: MomentNotice.Post) -> some View {
        Group {
            if let sha = post.thumb { MomentImageView(source: .photo(post: post.id, sha: sha)) } else if let card = post.card { GearView(load: card.load(.kg), height: 20).padding(6) } else { Text(post.text).font(.caption2).foregroundStyle(Color.ink2).lineLimit(3).padding(5) }
        }
        .frame(width: 60, height: 60)
        .background(Color.fill2)
        .clipShape(.rect(cornerRadius: 10))
        .accessibilityHidden(true)
    }

    private func load(before: Int?) async {
        guard let api = AccountStore.shared.signedIn, notices.isEmpty || before != nil || !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await api.notices(before: before)
            if before == nil { notices = page.notices } else { notices += page.notices.filter { new in !notices.contains { $0.id == new.id } } }
            (next, error) = (page.next, nil)
            if before == nil, let newest = page.notices.first { await MomentStore.shared.noticesRead(upTo: newest.at) }
        } catch { if !Task.isCancelled { self.error = error as? AccountError ?? .server } }
    }
}

/// 「我的 → 朋友圈」
struct MomentSettingsView: View {
    @AppStorage(MomentPref.autoPost) private var isAuto = true
    @AppStorage(MomentPref.autoScope) private var scope = MomentScope.everyone
    private var store: MomentStore { .shared }
    private static var ranges: [(Int, String)] { [(3, tr("最近三天")), (30, tr("最近一个月")), (180, tr("最近半年")), (0, tr("全部"))] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Toggle(isOn: $isAuto.animation()) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tr("练完自动发")).fontWeight(.medium)
                        Text(isAuto ? tr("不想发的那次，在总结里点「不发」") : tr("练完只保存，想发再发")).font(.footnote).foregroundStyle(Color.ink2)
                    }
                }
                .tint(Color.brand)
                .frame(minHeight: 70)
                .padding(.horizontal, 20)
                .accessibilityIdentifier("autoPost")
                if isAuto {
                    SmallHeader(tr("自动发到")).padding(.horizontal, 20)
                    ForEach([MomentScope.everyone, .friends]) { item in RadioRow(title: item.title, detail: item.explanation, isOn: scope == item) { scope = item } }
                }
                if let me = store.me {
                    SmallHeader(tr("允许看多久以前的")).padding(.horizontal, 20)
                    ForEach(Self.ranges, id: \.0) { days, title in RadioRow(title: title, isOn: me.profile.lookBackDays == days) { Task { await store.setLookBack(days) } } }
                    Text(tr("发到广场的不受影响。")).font(.footnote).foregroundStyle(Color.ink2).padding(.horizontal, 20).padding(.top, 8)
                }
            }
            .padding(.vertical, 8)
        }
        .pageBackground()
        .navigationTitle(tr("朋友圈"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
