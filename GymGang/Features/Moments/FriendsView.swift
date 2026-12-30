import SwiftUI

/// 「朋友」：谁这一周练了哪几天，新的朋友，加朋友
struct FriendsView: View {
    @Environment(Session.self) private var session
    @State private var path: [MomentRoute] = []
    @State private var list: AccountAPI.FriendList?
    @State private var saved = FriendsCache.saved
    @State private var error: AccountError?
    @State private var scanning = false
    @State private var showsCode = false
    @State private var signingIn = false
    @State private var busy: String?
    private var store: MomentStore { .shared }
    private var link: URL? { store.me.flatMap { me in AccountConfig.server?.appending(path: "u/\(me.profile.code)") } }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.isSignedIn { content } else {
                    SignInPrompt(title: tr("登录后加朋友"), detail: tr("看看朋友这一周练了哪几天，互相打气。训练不需要登录。"), signingIn: $signingIn)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                PageTitle(tr("朋友")) { if store.isSignedIn { addMenu } }.padding(.horizontal, 20).background { Color.page.ignoresSafeArea(edges: .top) }
            }
            .pageBackground()
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle(tr("朋友"))
            .momentDestinations { path.append($0) }
        }
        .sheet(isPresented: $signingIn) { NavigationStack { AccountView() } }
        .sheet(isPresented: $showsCode) { if let link { MyCodeView(link: link) } }
        .fullScreenCover(isPresented: $scanning) {
            FriendScanner { code in
                scanning = false
                path.append(.invite(code))
            }
        }
    }

    private var addMenu: some View {
        Menu {
            Button(tr("扫一扫"), systemImage: "qrcode.viewfinder") { scanning = true }
            if let link {
                Button(tr("我的二维码"), systemImage: "qrcode") { showsCode = true }
                ShareLink(item: link, message: Text(tr("加我为朋友，一起练。"))) { Label(tr("发邀请链接"), systemImage: "link") }
            }
        } label: { RoundKey(symbol: "plus", kind: .blue) }
            .accessibilityLabel(tr("加朋友"))
            .accessibilityIdentifier("addFriend")
    }

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let error { Text(error.localizedDescription).font(.subheadline).foregroundStyle(Color.ink2).padding(.horizontal, 8).padding(.bottom, 12) }
                if let requests = list?.requests, !requests.isEmpty {
                    VStack(spacing: 0) { ForEach(requests) { row($0) } }.tray()
                }
                let friends = list?.friends ?? saved
                if friends.isEmpty { if list != nil { lonely } } else { week(friends) }
                FriendRoutinesSection { path.append(.routines) }
                if let blocked = list?.blocked, !blocked.isEmpty {
                    SmallHeader(tr("黑名单"))
                    VStack(spacing: 0) {
                        ForEach(blocked) { person in Button { path.append(.person(person)) } label: { PlainRow(title: person.shownName) { Avatar(person: person) } }.buttonStyle(.plain) }
                    }
                    .card(padding: 10).tray()
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .refreshable {
            await load()
            await SharedRoutineStore.shared.loadFriends()
        }
        .task { await load() }
        .task { await SharedRoutineStore.shared.loadFriends() }
        // 从邀请链接加了朋友，回到这页要看得到
        .onChange(of: path.isEmpty) { if path.isEmpty { Task { await load() } } }
    }

    private func row(_ request: AccountAPI.FriendList.Request) -> some View {
        HStack(spacing: 8) {
            Button { path.append(.person(request.person)) } label: { PlainRow(title: request.person.shownName, detail: tr("想加你为朋友")) { Avatar(person: request.person, size: 42) } }.buttonStyle(.plain)
            Button(tr("接受")) { accept(request.person) }.buttonStyle(MainButtonStyle(height: 38)).frame(width: 76).disabled(busy != nil)
        }
        .padding(.horizontal, 8)
        .contextMenu { Button(tr("不接受"), systemImage: "xmark", role: .destructive) { Task { _ = await store.friend(request.id, .remove); await load() } } }
    }

    private var lonely: some View {
        VStack(spacing: 14) {
            if let link { CodeImage(link: link) }
            Text(tr("让朋友扫一扫，或者把链接发给 TA。加了朋友，就能看到彼此的训练。")).font(.subheadline).foregroundStyle(Color.ink2).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button(tr("扫一扫")) { scanning = true }.buttonStyle(MainButtonStyle(.quiet, height: 48))
                if let link { ShareLink(item: link, message: Text(tr("加我为朋友，一起练。"))) { Text(tr("发邀请链接")) }.buttonStyle(MainButtonStyle(height: 48)) }
            }
        }
        .frame(maxWidth: .infinity)
        .card()
        .tray()
    }

    // MARK: 这一周

    /// 从朋友发的动态里看出哪天练了什么，没发的看不到
    private func week(_ friends: [MomentFriend]) -> some View {
        let cal = Calendar.training, start = cal.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        let today = cal.dateComponents([.day], from: start, to: Date()).day ?? 0
        let posts = Dictionary(grouping: store.posts.values.filter { $0.card != nil && $0.date >= start }, by: \.author.id)
        let latest = Dictionary(store.posts.values.filter { $0.card != nil }.map { ($0.author.id, $0) }) { $0.at > $1.at ? $0 : $1 }
        let sorted = friends.sorted { (latest[$0.id]?.at ?? 0, $0.since) > (latest[$1.id]?.at ?? 0, $1.since) }
        return VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(tr("这一周")).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                HStack(spacing: 3) {
                    ForEach(Array(WeekdayText.letters(firstWeekday: 2).enumerated()), id: \.offset) { index, letter in
                        Text(letter).font(.caption2.weight(index == today ? .semibold : .regular)).foregroundStyle(index == today ? Color.link : .ink3).frame(width: WeekCells.width)
                    }
                }
                .accessibilityHidden(true)
            }
            .padding(.leading, 8).padding(.trailing, 18).padding(.top, 16).padding(.bottom, 8)
            LazyVStack(spacing: 0) {
                ForEach(sorted) { friend in
                    if friend.id != sorted.first?.id { Divider() }
                    let mine = posts[friend.id] ?? []
                    let days = Dictionary(mine.map { (cal.dateComponents([.day], from: start, to: $0.date).day ?? 0, trName($0.card?.name ?? "")) }) { a, _ in a }
                    Button { path.append(.person(friend.person)) } label: {
                        HStack(spacing: 10) {
                            Avatar(person: friend.person, size: 42)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(friend.person.shownName).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(1)
                                if let post = latest[friend.id] { Text(tr("\(trName(post.card?.name ?? ""))，\(momentAgo(post.date))")).font(.caption).foregroundStyle(Color.ink2).lineLimit(1) }
                            }
                            Spacer(minLength: 4)
                            WeekCells(days: days)
                        }
                        .frame(minHeight: 60)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(mine.isEmpty ? "" : tr("这周练了 \(days.count) 天"))
                }
            }
            .padding(.vertical, -10)
            .card(padding: 12)
            .tray()
        }
    }

    private func load() async {
        guard let api = AccountStore.shared.signedIn else { return }
        if store.me == nil { await store.loadMe() }
        do {
            let loaded = try await api.friends()
            (list, error) = (loaded, nil)
            saved = loaded.friends
            FriendsCache.save(loaded.friends)
        } catch { if !Task.isCancelled { self.error = error as? AccountError ?? .server } }
        await store.refresh(.friends)
        // 一页装不下这一周时再往前翻，最多翻三页
        let start = Calendar.training.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        for _ in 0..<3 {
            guard !Task.isCancelled, store.feeds[.friends]?.next != nil, let oldest = store.list(.friends).last, oldest.date >= start else { break }
            await store.more(.friends)
        }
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

/// 一周七格，练过的是橙色，写着练了什么
private struct WeekCells: View {
    static let width: CGFloat = 19
    /// 0 是周一
    let days: [Int: String]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<7, id: \.self) { day in
                RoundedRectangle(cornerRadius: 6).fill(days[day] == nil ? Color.well : .trained).frame(width: Self.width, height: 25)
                    .overlay { if let name = days[day] { Text(HistoryText.mark(name, isTight: true)).font(.fixed(11, .semibold)).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 1).foregroundStyle(Color.onTrained) } }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct CodeImage: View {
    let link: URL
    var body: some View {
        Group { if let code = QRCode.image(link.absoluteString) { Image(uiImage: code).interpolation(.none).resizable().accessibilityLabel(tr("我的二维码")) } else { Color.fill } }
            .frame(width: 168, height: 168)
            .padding(16)
            .background(.white, in: .rect(cornerRadius: 22))
    }
}

/// 我的二维码
private struct MyCodeView: View {
    @Environment(\.dismiss) private var dismiss
    let link: URL
    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                CodeImage(link: link).padding(.top, 20)
                Text(tr("让朋友扫一扫")).font(.subheadline).foregroundStyle(Color.ink2)
                Spacer()
                ShareLink(item: link, message: Text(tr("加我为朋友，一起练。"))) { Text(tr("发邀请链接")) }.buttonStyle(.main)
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .pageBackground()
            .navigationTitle(tr("我的二维码"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("关闭")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
