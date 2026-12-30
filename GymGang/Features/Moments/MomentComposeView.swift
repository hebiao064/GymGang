import SwiftUI

/// 正在写或正在改的一条
struct MomentCompose: Identifiable {
    var id = UUID()
    var text = "", card: MomentCard?, photos: [MomentPhoto] = []
    var scope = MomentPref.scope, people: [String] = [], mentions: [MomentPerson] = []
    var at: Date?
    var isEditing = false
    /// 点相机进来的，先打开相册
    var picksPhotos = false
    /// 从训练记录里发的，发出去后记下来，免得重复
    var workoutID: UUID?
    /// 朋友在下面说过话，改成广场会把他们的话也公开
    var staysPrivate = false

    init(picksPhotos: Bool = false) { self.picksPhotos = picksPhotos }
    @MainActor init(_ workout: Workout) { (card, workoutID) = (MomentCard(workout, until: workout.endedAt ?? Date()), workout.id) }
    init(_ post: MomentPost) {
        (id, text, card, photos) = (UUID(uuidString: post.id) ?? UUID(), post.text, post.card, post.photos)
        (scope, people, mentions, at, isEditing) = (post.scope, post.people, post.mentions, post.date, true)
        let others = post.comments.contains { $0.author.id != post.author.id || $0.replyTo.map { $0.id != post.author.id } ?? false }
        staysPrivate = post.scope != .everyone && (post.likes.count > (post.likes.mine ? 1 : 0) || others || post.commentCount > post.comments.count)
    }
    init(_ item: MomentOutbox.Item) {
        (id, text, card, photos) = (item.id, item.text, item.card, item.photos)
        (scope, people, mentions, at, isEditing) = (item.scope, item.people, item.mentions, item.at, true)
    }
    /// 选朋友的两种要先选人
    var needsPeople: Bool { (scope == .only || scope == .except) && people.isEmpty }
    var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && card == nil && photos.isEmpty }
}

/// 「发表」
struct MomentComposeView: View {
    @Environment(\.dismiss) private var dismiss
    @State var compose: MomentCompose
    @State private var isLeaving = false
    @State private var isAsking = false
    @FocusState private var writing: Bool
    private let limit = 500

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    TextField(tr("这一刻的想法…"), text: Binding { compose.text } set: { compose.text = String($0.prefix(limit)) }, axis: .vertical)
                        .font(.title3)
                        .lineLimit(3...12)
                        .focused($writing)
                        .accessibilityIdentifier("composeText")
                    if compose.text.count > limit - 60 { Text("\(compose.text.count) / \(limit)").font(.footnote.monospacedDigit()).foregroundStyle(Color.ink2).frame(maxWidth: .infinity, alignment: .trailing) }
                    photos.padding(.top, 18)
                    if let card = compose.card {
                        MomentCardView(card: card, leavesCorner: true).overlay(alignment: .topTrailing) {
                            if !(compose.text.isEmpty && compose.photos.isEmpty) {
                                Button { compose.card = nil } label: { Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(Color.ink2).frame(width: 44, height: 44).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel(tr("去掉训练卡片"))
                            }
                        }
                        .padding(.top, 14)
                        if card.hasDetail { MomentDetailNote().font(.footnote).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true).padding(.top, 10) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                VStack(spacing: 0) {
                    NavigationLink { ScopePage(compose: $compose) } label: { row(tr("谁可以看"), "eye", scope) }.accessibilityIdentifier("scope")
                    Color.hairline.frame(height: 1).padding(.leading, 54)
                    NavigationLink { FriendPicker(title: tr("提醒谁看"), limit: 10, selection: Binding { compose.mentions.map(\.id) } set: { _ in }) { compose.mentions = $0 } } label: { row(tr("提醒谁看"), "at", compose.mentions.map(\.shownName).joined(separator: tr("、"))) }
                }
                .buttonStyle(.plain)
                .padding(.top, 26)
                .padding(.bottom, 30)
            }
            .scrollDismissesKeyboard(.interactively)
            .pageBackground()
            .navigationTitle(compose.isEditing ? tr("编辑") : tr("发表"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { if compose.isEmpty || compose.isEditing { dismiss() } else { isLeaving = true } } }
                ToolbarItem(placement: .confirmationAction) { Button(compose.isEditing ? tr("保存") : tr("发表"), action: send).fontWeight(.semibold).disabled(compose.isEmpty || compose.needsPeople).accessibilityIdentifier("publish") }
            }
            .confirmationDialog(tr("不发了？写的内容不会保留。"), isPresented: $isLeaving, titleVisibility: .visible) {
                Button(tr("不发了"), role: .destructive) { dismiss() }
                Button(tr("接着写"), role: .cancel) {}
            }
        }
        .tint(Color.link)
        .interactiveDismissDisabled(!compose.isEmpty)
        .asksBeforePosting($isAsking, then: send)
        .task { if !compose.picksPhotos, !compose.isEditing { writing = true } }
    }

    private var photos: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(96), spacing: 6), count: 3), alignment: .leading, spacing: 6) {
            ForEach(compose.photos, id: \.sha) { photo in DraftPhoto(photo: photo, postID: compose.id.uuidString.lowercased(), size: 96) { compose.photos.removeAll { $0 == photo } } }
            if compose.photos.count < 9 {
                PhotoAdder(photos: $compose.photos, opensLibrary: compose.picksPhotos) { Image(systemName: "plus").font(.title2).foregroundStyle(Color.ink2).frame(width: 96, height: 96).background(Color.fill, in: .rect(cornerRadius: 10)) }
            }
        }
        .fixedSize()
    }

    private func row(_ title: String, _ symbol: String, _ value: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title3).frame(width: 24)
            Text(title)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(compose.needsPeople && symbol == "eye" ? Color.danger : .ink2).lineLimit(1)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.sleeve)
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, 20)
        .frame(minHeight: 58)
        .contentShape(.rect)
    }
    private var scope: String { compose.needsPeople ? tr("还没选朋友") : compose.people.isEmpty || compose.scope.isOpen ? compose.scope.title : tr("\(compose.scope.title)，\(compose.people.count) 位") }

    private func send() {
        guard !compose.isEmpty, !compose.needsPeople else { return }
        guard MomentStore.shared.hasName, MomentStore.shared.hasAgreed else { return isAsking = true }
        MomentStore.shared.send(.init(id: compose.id, text: compose.text.trimmingCharacters(in: .whitespacesAndNewlines), card: compose.card, scope: compose.scope, people: compose.scope.isOpen ? [] : compose.people, mentions: compose.mentions, photos: compose.photos, at: compose.at ?? Date()))
        if let id = compose.workoutID { WorkoutPosts.shared.posted(id) }
        dismiss()
    }
}

extension MomentScope {
    /// 不用逐个选朋友
    var isOpen: Bool { self != .only && self != .except }
}

private struct ScopePage: View {
    @Binding var compose: MomentCompose
    @State private var friends: [MomentFriend] = []
    @State private var picking: MomentScope?

    var body: some View {
        ScrollView {
            RowGroup {
                ForEach(MomentScope.allCases) { scope in
                    let isLocked = scope == .everyone && compose.staysPrivate
                    RadioRow(title: scope.title, detail: isLocked ? tr("有朋友赞过或评论过，想公开请重新发一条") : scope.explanation, isOn: compose.scope == scope) {
                        if compose.scope.isOpen || scope.isOpen { if compose.scope != scope, !scope.isOpen { compose.people = [] } }
                        compose.scope = scope
                        if !scope.isOpen, compose.people.isEmpty { picking = scope }
                    }
                    .disabled(isLocked)
                    .opacity(isLocked ? 0.55 : 1)
                    if !scope.isOpen, compose.scope == scope { chosen(scope) }
                }
            }
            .padding(14)
        }
        .pageBackground()
        .navigationTitle(tr("谁可以看"))
        .navigationBarTitleDisplayMode(.inline)
        .task { friends = await FriendsCache.load() }
        .navigationDestination(item: $picking) { scope in FriendPicker(title: scope.title, limit: 200, selection: $compose.people) { compose.people = $0.map(\.id) } }
    }

    private func chosen(_ scope: MomentScope) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(friends.filter { compose.people.contains($0.id) }) { Avatar(person: $0.person, size: 40).accessibilityLabel($0.person.shownName) }
                Button { picking = scope } label: { Image(systemName: "plus").font(.body.weight(.medium)).foregroundStyle(Color.ink).frame(width: 40, height: 40).background(Color.fill, in: .circle).frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel(tr("选朋友"))
            }
            .padding(.leading, 54)
            .padding(.trailing, 16)
        }
        .scrollIndicators(.hidden)
        .padding(.bottom, 12)
    }
}

/// 写动态时用的朋友名单，读不到就用上次的
@MainActor enum FriendsCache {
    private static let file = "moments-friends.json"
    static func load() async -> [MomentFriend] {
        if let list = try? await AccountStore.shared.signedIn?.friends() { save(list.friends); return list.friends }
        return saved
    }
    static var saved: [MomentFriend] { AccountFiles.read([MomentFriend].self, file) ?? [] }
    static func save(_ friends: [MomentFriend]) { AccountFiles.write(friends, file) }
    static func clear() { AccountFiles.delete(file) }
}

private struct FriendPicker: View {
    let title: String
    let limit: Int
    @Binding var selection: [String]
    let onChange: ([MomentPerson]) -> Void
    @State private var friends: [MomentFriend] = FriendsCache.saved
    @State private var picked: Set<String> = []
    @State private var isLoaded = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if friends.isEmpty { Text(isLoaded ? tr("还没有朋友") : tr("正在读取…")).foregroundStyle(Color.ink2).frame(maxWidth: .infinity, alignment: .leading).padding(20) }
                ForEach(friends) { friend in
                    let on = picked.contains(friend.id)
                    Button {
                        if on { picked.remove(friend.id) } else if picked.count < limit { picked.insert(friend.id) }
                        onChange(friends.filter { picked.contains($0.id) }.map(\.person))
                    } label: {
                        PlainRow(title: friend.person.shownName) { Avatar(person: friend.person) } trailing: { Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? Color.brand : .sleeve) }.padding(.horizontal, 20)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.vertical, 8)
        }
        .pageBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { picked = Set(selection) }
        .task {
            friends = await FriendsCache.load()
            isLoaded = true
        }
    }
}

// MARK: 发第一条之前

extension View {
    /// 发第一条之前问一次：同意用户协议，以及别人会看到什么名字。昵称可能是 Apple 登录时带来的真名，不能直接拿去公开。
    /// 评论不问名字，和以前一样
    func asksBeforePosting(_ isAsking: Binding<Bool>, isComment: Bool = false, then action: @escaping () -> Void) -> some View { modifier(PostingAlert(isAsking: isAsking, isComment: isComment, action: action)) }
}

private struct PostingAlert: ViewModifier {
    @AppStorage(Pref.nickname) private var nickname = ""
    @Environment(\.openURL) private var openURL
    @Binding var isAsking: Bool
    let isComment: Bool
    let action: () -> Void
    @State private var name = ""
    @State private var failure: String?
    private var store: MomentStore { .shared }
    private var needsName: Bool { !isComment && !store.hasName }

    func body(content: Content) -> some View {
        content
            .onChange(of: isAsking) { if isAsking, failure == nil { name = nickname } }
            .alert(needsName ? tr("用什么名字发？") : tr("发之前，请先同意用户协议"), isPresented: $isAsking) {
                if needsName { TextField(tr("昵称"), text: $name).accessibilityIdentifier("publicName") }
                Button(store.hasAgreed ? tr("用这个名字") : tr("同意并继续"), action: save)
                if !store.hasAgreed, let terms = AccountConfig.terms { Button(tr("看用户协议")) { openURL(terms) } }
                Button(tr("取消"), role: .cancel) { failure = nil }
            } message: { Text(message) }
    }
    private var message: String {
        let about = needsName ? failure ?? tr("能看到这条动态的人都会看到这个名字。以后可以在「我的」里改。") : nil
        let rules = store.hasAgreed ? nil : tr("继续就表示你同意用户协议：不发色情、仇恨、威胁、骚扰和广告。违规的内容会被删除，发的人可能被禁止发布。")
        return [about, rules].compactMap(\.self).joined(separator: "\n\n")
    }
    private func save() {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20)), asksName = needsName
        Task {
            // 等提示框收起，再做下一步或重新问
            try? await Task.sleep(for: .milliseconds(350))
            if asksName {
                guard !name.isEmpty else { return ask(tr("名字不能空着。")) }
                do { try await store.confirmName(name) } catch { return ask(error.localizedDescription) }
            }
            failure = nil
            store.agree()
            if isComment || store.hasName { action() }
        }
    }
    private func ask(_ message: String) { (failure, isAsking) = (message, true) }
}
