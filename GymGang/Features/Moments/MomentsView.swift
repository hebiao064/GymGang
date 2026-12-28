import SwiftUI

enum MomentRoute: Hashable {
    case person(MomentPerson), post(String), invite(String), notices, friends, permissions(MomentPerson)
}

/// 「朋友圈」：广场和朋友两页
struct MomentsView: View {
    @Environment(Session.self) private var session
    @AppStorage(MomentPref.tab) private var tab = MomentTab.plaza
    @State private var path: [MomentRoute] = []
    @State private var composing: MomentCompose?
    @State private var signingIn = false
    /// 朋友页的封面滚过去之后，顶部变白
    @State private var isPastCover = false
    private var store: MomentStore { .shared }

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $path) {
            Group {
                if !AccountConfig.isAvailable { message(tr("这个版本没有连接服务器"), tr("朋友圈需要账号和服务器，训练功能不受影响。")) } else if !store.isSignedIn {
                    message(tr("登录后看朋友圈"), tr("看看大家今天练了什么，也可以把自己的训练发出去。训练不需要登录。")) {
                        Button(tr("登录")) { signingIn = true }.buttonStyle(.main)
                    }
                } else {
                    MomentFeed(tab: tab, isPastCover: $isPastCover, composing: $composing) { path.append($0) }.id(tab)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { if tab == .plaza || !store.isSignedIn { header(onCover: false) } }
            .overlay(alignment: .top) { if tab == .friends, store.isSignedIn { header(onCover: !isPastCover) } }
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

    private func header(onCover: Bool) -> some View {
        HStack(spacing: 20) {
            ForEach(MomentTab.allCases) { item in
                Button { withAnimation(.snappy(duration: 0.2)) { (tab, isPastCover) = (item, false) } } label: {
                    Text(item.title).font(.title2.bold()).foregroundStyle(onCover ? .white.opacity(item == tab ? 1 : 0.7) : item == tab ? Color.ink : .ink2).frame(minHeight: 48).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item == tab ? [.isSelected, .isHeader] : [])
            }
            Spacer()
            if store.isSignedIn {
                // 点一下直接写，长按选只发文字或拍照
                Menu {
                    Button(tr("只发文字"), systemImage: "text.alignleft") { composing = MomentCompose() }
                    Button(tr("朋友"), systemImage: "person.badge.plus") { path.append(.friends) }
                } label: {
                    Image(systemName: "camera").font(.title3.weight(.medium)).foregroundStyle(onCover ? .white : Color.ink).frame(width: 48, height: 48).contentShape(.rect)
                } primaryAction: { composing = MomentCompose(picksPhotos: true) }
                    .accessibilityLabel(tr("发朋友圈"))
                    .accessibilityIdentifier("compose")
                    .padding(.trailing, -12)
            }
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 52)
        .background { if !onCover { Color.page.ignoresSafeArea(edges: .top) } }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func message(_ title: String, _ detail: String, @ViewBuilder button: () -> some View = { EmptyView() }) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.title2.bold())
                Text(detail).foregroundStyle(Color.ink2).padding(.bottom, 12)
                button()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
    }
}

extension View {
    func momentDestinations(_ open: @escaping (MomentRoute) -> Void) -> some View {
        navigationDestination(for: MomentRoute.self) { route in
            switch route {
            case .person(let person): MomentPersonView(person: person, open: open)
            case .post(let id): MomentPostPage(id: id, open: open)
            case .invite(let code): MomentInviteView(code: code, open: open)
            case .notices: MomentNoticesView(open: open)
            case .friends: MomentFriendsView(open: open)
            case .permissions(let person): MomentPermissionsView(person: person)
            }
        }
    }
}

/// 封面：蓝灰底上一根杠铃，右下角是名字和头像
struct MomentCover: View {
    let person: MomentPerson
    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(colors: [Color(hex: 0x4A6285), Color(hex: 0x8CA2C1)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Color(hex: 0x33455F).frame(height: 58)
            BarbellView(plates: [45, 45], isPounds: true, showsNumbers: false, ink: Color(hex: 0x1C2637), metal: Color(hex: 0x8FA2BD)).frame(height: 100).padding(.horizontal, 36).padding(.bottom, 30)
        }
        .frame(height: 272)
        .accessibilityHidden(true)
        .overlay(alignment: .bottomTrailing) {
            HStack(alignment: .top, spacing: 14) {
                Text(person.shownName).font(.title3.weight(.semibold)).foregroundStyle(.white).shadow(color: .black.opacity(0.35), radius: 3, y: 1).lineLimit(1).padding(.top, 16)
                Avatar(person: person, size: 72).padding(3).background(Color.page, in: .circle)
            }
            .padding(.trailing, 18)
            .offset(y: 26)
        }
    }
}

private struct MomentFeed: View {
    @Environment(\.scenePhase) private var phase
    let tab: MomentTab
    @Binding var isPastCover: Bool
    @Binding var composing: MomentCompose?
    let open: (MomentRoute) -> Void
    @State private var replying: MomentReply?
    private var store: MomentStore { .shared }

    var body: some View {
        let posts = store.list(tab), waiting = store.waiting(tab), feed = store.feeds[tab] ?? .init()
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if tab == .friends, let me = store.me?.person {
                        Button { open(.person(me)) } label: { MomentCover(person: me) }.buttonStyle(.plain).accessibilityLabel(tr("我的朋友圈"))
                        Color.clear.frame(height: 40)
                    }
                    if store.unread > 0 { unread }
                    if store.me?.profile.name.isEmpty == true { MomentNameField() }
                    if feed.error == .offline { note(tr("没有网络，显示的是上次的内容")) } else if let error = feed.error { note(error.code == "not_found" ? tr("服务器版本太旧，还没有朋友圈。更新服务器后就能用。") : error.localizedDescription) }
                    if tab == .friends, store.me?.friends == 0, feed.error == nil { lonely }
                    ForEach(waiting) { MomentWaitingView(item: $0, composing: $composing) }
                    ForEach(posts) { post in
                        MomentPostView(post: post, open: open, composing: $composing) { comment in
                            replying = MomentReply(postID: post.id, comment: comment)
                            Task {
                                // 等键盘出来再滚，露出正在评论的那条
                                try? await Task.sleep(for: .milliseconds(350))
                                withAnimation { proxy.scrollTo(post.id, anchor: .bottom) }
                            }
                        }
                        .id(post.id)
                        .onAppear { if post.id == posts.last?.id { Task { await store.more(tab) } } }
                    }
                    footer(feed, isEmpty: posts.isEmpty && waiting.isEmpty)
                }
            }
            .ignoresSafeArea(edges: tab == .friends ? .top : [])
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + (tab == .friends ? 0 : $0.contentInsets.top) > 190 } action: { _, past in if tab == .friends { withAnimation(.easeOut(duration: 0.15)) { isPastCover = past } } }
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
                Image(systemName: "heart.text.square").font(.title3)
                Text(tr("\(store.unread) 条新消息")).font(.callout.weight(.semibold))
            }
            .foregroundStyle(Color.onPale)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(Color.pale, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .accessibilityIdentifier("notices")
    }

    private var lonely: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tr("还没有朋友")).font(.title3.weight(.semibold))
            Text(tr("加了朋友，就能看到彼此的训练。")).font(.subheadline).foregroundStyle(Color.ink2)
            Button(tr("加第一个朋友")) { open(.friends) }.buttonStyle(.main).padding(.top, 14)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 18)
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
                TextField(tr("昵称"), text: $name).submitLabel(.done).onSubmit(save).padding(.horizontal, 16).frame(minHeight: 48).background(Color.page, in: .capsule)
                Button(tr("好", "done"), action: save).buttonStyle(MainButtonStyle(height: 48)).frame(width: 84).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isBusy)
            }
        }
        .padding(16)
        .background(Color.fill2, in: .rect(cornerRadius: 18))
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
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

/// 单独一条，从消息或链接点进来
struct MomentPostPage: View {
    let id: String
    let open: (MomentRoute) -> Void
    @State private var replying: MomentReply?
    @State private var composing: MomentCompose?
    @State private var isMissing = false

    var body: some View {
        ScrollView {
            if let post = MomentStore.shared.posts[id] {
                MomentPostView(post: post, open: open, composing: $composing) { replying = MomentReply(postID: id, comment: $0) }
            } else if isMissing { ContentUnavailableView(tr("看不到了，可能已经删除。"), systemImage: "eye.slash").padding(.top, 80) } else { ProgressView().padding(.top, 80).frame(maxWidth: .infinity) }
        }
        .pageBackground()
        .navigationTitle(tr("详情"))
        .navigationBarTitleDisplayMode(.inline)
        .replyBar($replying)
        .sheet(item: $composing) { MomentComposeView(compose: $0) }
        .task { isMissing = !(await MomentStore.shared.reload(id)) }
    }
}
