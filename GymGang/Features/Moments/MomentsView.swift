import SwiftUI

enum MomentRoute: Hashable {
    case person(MomentPerson), post(String), exercise(String), invite(String), notices, permissions(MomentPerson), routines
}

/// 「朋友圈」：广场和朋友两页
struct MomentsView: View {
    @Environment(Session.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(MomentPref.tab) private var tab = MomentTab.plaza
    @State private var path: [MomentRoute] = []
    @State private var composing: MomentCompose?
    @State private var signingIn = false
    private var store: MomentStore { .shared }

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $path) {
            Group {
                if store.isSignedIn { MomentFeed(tab: tab, composing: $composing) { path.append($0) }.id(tab) } else {
                    SignInPrompt(title: tr("登录后看朋友圈"), detail: tr("看看大家今天练了什么，也可以把自己的训练发出去。训练不需要登录。"), signingIn: $signingIn)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { header }
            .pageBackground()
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle(tr("朋友圈"))
            .momentDestinations { path.append($0) }
        }
        .sheet(item: $composing) { MomentComposeView(compose: $0) }
        .sheet(isPresented: $signingIn) { NavigationStack { AccountView() } }
        .onChange(of: session.momentRoute, initial: true) { _, route in
            guard let route else { return }
            session.momentRoute = nil
            if store.isSignedIn { path = [route] } else { signingIn = true }
        }
        .alert(tr("没有完成"), isPresented: Binding { store.problem != nil } set: { if !$0 { store.problem = nil } }) { Button(tr("好"), role: .cancel) {} } message: { Text(store.problem ?? "") }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ForEach(MomentTab.allCases) { item in
                Button { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { tab = item } } label: {
                    Text(item.title)
                        .sized(item == tab ? 29 : 21, item == tab ? .bold : .semibold, as: .title)
                        .foregroundStyle(item == tab ? Color.ink : .ink3)
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .frame(minWidth: 44, minHeight: 48).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item == tab ? [.isSelected, .isHeader] : [])
            }
            Spacer(minLength: 0)
            if store.isSignedIn {
                Button { path.append(.notices) } label: {
                    RoundKey(symbol: "bell", kind: .gray)
                        .overlay(alignment: .topTrailing) {
                            if store.unread > 0 {
                                Circle().fill(Color.brand).frame(width: 9, height: 9)
                                    .padding(2).background(Color.page, in: .circle).offset(x: -3, y: 5)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("消息"))
                .accessibilityValue(store.unread > 0 ? tr("\(store.unread) 条新消息") : "")
                .accessibilityIdentifier("momentBell")
                // 点一下直接写，长按只发文字
                Menu { Button(tr("只发文字"), systemImage: "text.alignleft") { composing = MomentCompose() } } label: {
                    RoundKey(symbol: "camera", kind: .blue)
                } primaryAction: { composing = MomentCompose(picksPhotos: true) }
                .accessibilityLabel(tr("发朋友圈"))
                .accessibilityIdentifier("compose")
            }
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 64)
        .background { Color.page.ignoresSafeArea(edges: .top) }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// 没登录时，朋友圈和朋友页显示这个
struct SignInPrompt: View {
    let title: String
    let detail: String
    @Binding var signingIn: Bool
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(AccountConfig.isAvailable ? title : tr("这个版本没有连接服务器")).font(.title3.weight(.semibold))
                Text(AccountConfig.isAvailable ? detail : tr("朋友圈需要账号和服务器，训练功能不受影响。")).font(.subheadline).foregroundStyle(Color.ink2).padding(.bottom, 10)
                if AccountConfig.isAvailable { Button(tr("登录")) { signingIn = true }.buttonStyle(.main) }
            }
            .card()
            .tray()
            .padding(14)
        }
    }
}

extension View {
    func momentDestinations(_ open: @escaping (MomentRoute) -> Void) -> some View {
        navigationDestination(for: MomentRoute.self) { route in
            switch route {
            case .person(let person): MomentPersonView(person: person, open: open)
            case .post(let id): MomentPostPage(id: id, open: open)
            case .exercise(let key): MomentExercisePage(key: key)
            case .invite(let code): MomentInviteView(code: code, open: open)
            case .notices: MomentNoticesView(open: open)
            case .permissions(let person): MomentPermissionsView(person: person)
            case .routines: FriendRoutinesView()
            }
        }
    }
}

/// 个人页顶上的名片，后面露出半片大杠铃片
struct PersonCard: View {
    let person: MomentPerson
    var body: some View {
        HStack(spacing: 14) {
            Avatar(person: person, size: 64)
            Text(person.shownName).font(.title2.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(2).minimumScaleFactor(0.7)
            Spacer(minLength: 60)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
        .background {
            Surface(color: .fill2, radius: 18)
                .overlay(alignment: .trailing) { BigPlate().frame(width: 190, height: 190).offset(x: 62) }
                .clipShape(.rect(cornerRadius: 18))
        }
        .tray()
        .accessibilityElement(children: .combine)
    }
}

private struct MomentFeed: View {
    @Environment(\.scenePhase) private var phase
    @Environment(Session.self) private var session
    let tab: MomentTab
    @Binding var composing: MomentCompose?
    let open: (MomentRoute) -> Void
    @State private var replying: MomentReply?
    private var store: MomentStore { .shared }

    var body: some View {
        let posts = store.list(tab), waiting = store.waiting(tab), feed = store.feeds[tab] ?? .init()
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if store.unread > 0 { unread }
                    if store.me?.profile.name.isEmpty == true { MomentNameField() }
                    if feed.error == .offline { note(tr("没有网络，显示的是上次的内容")) } else if let error = feed.error { note(error.code == "not_found" ? tr("服务器版本太旧，还没有朋友圈。更新服务器后就能用。") : error.localizedDescription) }
                    if tab == .friends, store.me?.friends == 0, feed.error == nil { lonely }
                    ForEach(waiting) { MomentWaitingView(item: $0, open: open, composing: $composing) }
                    ForEach(posts) { post in
                        MomentPostView(post: post, open: open, composing: $composing) { comment in
                            replying = MomentReply(postID: post.id, comment: comment)
                            Task {
                                // 等键盘出来再滚，露出正在评论的那条
                                try? await Task.sleep(for: .milliseconds(350))
                                proxy.scrollTo(post.id, anchor: .bottom)
                            }
                        }
                        .id(post.id)
                        .onAppear { if post.id == posts.last?.id { Task { await store.more(tab) } } }
                    }
                    footer(feed, isEmpty: posts.isEmpty && waiting.isEmpty)
                }
                .padding(.top, 4)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await store.refresh(tab) }
        }
        .replyBar($replying)
        .task { await store.refresh(tab) }
        .onChange(of: phase) { if phase == .active { Task { await store.refresh(tab) } } }
    }

    private var unread: some View {
        Button { open(.notices) } label: {
            HStack(spacing: 10) {
                Image(systemName: "ellipsis.bubble").font(.callout.weight(.medium))
                Text(tr("\(store.unread) 条新消息")).font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.right").font(.footnote)
            }
            .foregroundStyle(Color.onPale)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.pale, in: .rect(cornerRadius: 13))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.bottom, 13)
        .accessibilityIdentifier("notices")
    }

    private var lonely: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tr("还没有朋友")).font(.headline)
            Text(tr("加了朋友，就能看到彼此的训练。")).font(.subheadline).foregroundStyle(Color.ink2)
            Button(tr("加第一个朋友")) { session.tab = .friends }.buttonStyle(.main).padding(.top, 12)
        }
        .card()
        .tray()
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }

    @ViewBuilder private func footer(_ feed: MomentStore.Feed, isEmpty: Bool) -> some View {
        Group {
            if feed.isLoading, isEmpty || feed.next != nil { ProgressView().frame(maxWidth: .infinity) } else if isEmpty, tab == .plaza, feed.isLoaded { Text(tr("广场上还没有人发，练完来发第一条。")) } else if !isEmpty, feed.next == nil { Text(tr("没有更多了")) }
        }
        .font(.subheadline)
        .foregroundStyle(Color.ink2)
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
    }

    private func note(_ text: String) -> some View { Text(text).font(.subheadline).foregroundStyle(Color.ink2).padding(.horizontal, 20).padding(.vertical, 8) }
}

/// 第一次用时先起个名字
private struct MomentNameField: View {
    @State private var name = ""
    @State private var isBusy = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("先起个名字，朋友才认得出你")).font(.callout.weight(.semibold))
            HStack(spacing: 8) {
                TextField(tr("昵称"), text: $name).submitLabel(.done).onSubmit(save).padding(.horizontal, 16).frame(minHeight: 48).background(Color.well, in: .rect(cornerRadius: 14))
                Button(tr("好", "done"), action: save).buttonStyle(MainButtonStyle(height: 48)).frame(width: 84).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isBusy)
            }
        }
        .card()
        .tray()
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }
    private func save() {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        guard !name.isEmpty, !isBusy else { return }
        isBusy = true
        Task {
            do { try await MomentStore.shared.setName(name) } catch { MomentStore.shared.problem = error.localizedDescription }
            isBusy = false
        }
    }
}

/// 单独一条，从列表、消息或链接点进来。训练在这里才看得到每一组
struct MomentPostPage: View {
    let id: String
    let open: (MomentRoute) -> Void
    @State private var replying: MomentReply?
    @State private var composing: MomentCompose?
    @State private var isMissing = false
    @State private var isLoading = true
    private var store: MomentStore { .shared }

    var body: some View {
        ScrollView {
            if let item = store.outbox.item(id) { MomentWaitingView(item: item, open: open, composing: $composing, isDetail: true) } else if let post = store.posts[id] {
                MomentPostView(post: post, open: open, composing: $composing, detail: .init(isLoading: isLoading) { Task { await load() } }) { replying = MomentReply(postID: id, comment: $0) }
            } else if isMissing { ContentUnavailableView(tr("看不到了，可能已经删除。"), systemImage: "eye.slash").padding(.top, 80) } else { ProgressView().padding(.top, 80).frame(maxWidth: .infinity) }
        }
        .pageBackground()
        .navigationTitle(tr("详情"))
        .navigationBarTitleDisplayMode(.inline)
        .replyBar($replying)
        .sheet(item: $composing) { MomentComposeView(compose: $0) }
        .task { await load() }
    }
    private func load() async {
        isLoading = true
        isMissing = !(await store.reload(id))
        isLoading = false
    }
}
