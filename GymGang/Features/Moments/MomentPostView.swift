import SwiftUI

/// 正在回复哪一条；comment 为空就是评论动态本身
struct MomentReply: Equatable {
    var postID: String
    var comment: MomentComment?
}

/// 时间线里的一条
struct MomentPostView: View {
    let post: MomentPost
    let open: (MomentRoute) -> Void
    @Binding var composing: MomentCompose?
    /// 详情页才有：每个动作每组的重量，读到哪一步了
    var detail: MomentDetail.Loading?
    let onComment: (MomentComment?) -> Void
    @State private var isDeleting = false
    @State private var isBlocking = false
    /// 点过删除或加入黑名单，确认框才装上：滚动时每条都装两个很慢
    @State private var asks = false
    @State private var reporting: MomentReport?
    @State private var shown: PhotoViewer.Page?
    private var store: MomentStore { .shared }
    private var isMine: Bool { post.author.relation == .me }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button { open(.person(post.author)) } label: {
                    HStack(spacing: 11) {
                        Avatar(person: post.author, size: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(post.author.shownName).font(.callout.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(1)
                            Text(when).sized(12.5, as: .caption).foregroundStyle(Color.ink3).lineLimit(2)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(tr("看\(post.author.shownName)的朋友圈"))
                .accessibilityValue(when)
                Spacer(minLength: 4)
                more
            }
            .frame(minHeight: 51)
            MomentContent(post: post, open: detail == nil ? openPost : nil) { shown = $0 }
            if let detail, let card = post.card { MomentDetail(card: card, loading: detail, open: open) }
            actions
            if post.likes.count > 0 || !post.comments.isEmpty { talk }
        }
        .contentShape(.rect)
        .onTapGesture { if detail == nil { openPost() } }
        .padding(.bottom, 14)
        .overlay(alignment: .bottom) { if detail == nil { Color.hairline.frame(height: 0.75) } }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .momentReport($reporting)
        .fullScreenCover(item: $shown) { PhotoViewer(photos: post.photos, postID: post.id, page: $0.id) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("moment")
    }

    private func openPost() { open(.post(post.id)) }

    // MARK: 时间和操作

    private var when: String {
        if let ms = post.publishesAt {
            let date = Date(ms: ms)
            if date > .now { return tr("\(date.formatted(date: .omitted, time: .shortened)) 发出") }
        }
        return [momentAgo(post.date), isMine && post.scope != .everyone ? post.scope.title : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var more: some View {
        Menu {
            if isMine {
                Button(tr("编辑"), systemImage: "pencil") { composing = MomentCompose(post) }
                Button(tr("删除"), systemImage: "trash", role: .destructive) { (asks, isDeleting) = (true, true) }
            } else {
                Button(tr("举报"), systemImage: "exclamationmark.triangle") { reporting = .init(target: .post(post.id), person: post.author) }
                Button(tr("加入黑名单"), systemImage: "hand.raised", role: .destructive) { (asks, isBlocking) = (true, true) }
            }
        } label: { Image(systemName: "ellipsis").font(.callout.weight(.medium)).foregroundStyle(Color.ink2).frame(width: 44, height: 44).contentShape(.rect) }
            .accessibilityLabel(tr("更多"))
            .accessibilityIdentifier("momentMore")
            .background { if asks { questions } }
    }
    private var questions: some View {
        Color.clear
            .confirmationDialog(tr("删除这条动态？"), isPresented: $isDeleting, titleVisibility: .visible) {
                Button(tr("删除"), role: .destructive) { withAnimation { store.delete(post.id) } }
                Button(tr("取消"), role: .cancel) {}
            } message: { if post.card != nil { Text(tr("训练记录还在，只删掉朋友圈里的这条。")) } }
            .confirmationDialog(tr("把\(post.author.shownName)加入黑名单？"), isPresented: $isBlocking, titleVisibility: .visible) {
                Button(tr("加入黑名单"), role: .destructive) { Task { _ = await store.setPerson(post.author.id, .init(blocked: true)) } }
                Button(tr("取消"), role: .cancel) {}
            } message: { Text(tr("加入黑名单后，你们互相看不到对方的任何内容。")) }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            action(post.likes.mine ? "heart.fill" : "heart", post.likes.count, isOn: post.likes.mine) { Task { await store.like(post.id) } }
                .accessibilityLabel(post.likes.mine ? tr("取消赞") : tr("赞"))
                .accessibilityIdentifier("like")
            action("bubble", post.commentCount, isOn: false) { onComment(nil) }
                .accessibilityLabel(tr("评论"))
                .accessibilityIdentifier("comment")
            Spacer(minLength: 0)
            if post.card?.hasDetail == true { MomentTemplateButton(post: post) }
        }
        .frame(minHeight: 52)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
    private func action(_ symbol: String, _ count: Int, isOn: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.title3).foregroundStyle(isOn ? Color.link : .ink)
                if count > 0 { Text("\(count)").font(.subheadline.weight(.semibold)).foregroundStyle(isOn ? Color.link : .ink).contentTransition(.numericText()) }
            }
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(count > 0 ? "\(count)" : "")
    }

    // MARK: 赞和评论

    private var talk: some View {
        VStack(alignment: .leading, spacing: 4) {
            if post.likes.count > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "heart").font(.footnote).foregroundStyle(Color.link).accessibilityLabel(tr("赞"))
                    Text(likes).fixedSize(horizontal: false, vertical: true)
                }
            }
            if post.likes.count > 0, !post.comments.isEmpty { Color.hairline.frame(height: 1).padding(.vertical, 3) }
            if post.commentCount > post.comments.count { Text(tr("只显示最近 \(post.comments.count) 条评论")).font(.footnote).foregroundStyle(Color.ink2) }
            ForEach(post.comments) { comment in
                Text(line(comment))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                    .onTapGesture { onComment(comment) }
                    .contextMenu {
                        if comment.author.id != store.me?.profile.id { Button(tr("回复"), systemImage: "arrowshape.turn.up.left") { onComment(comment) } }
                        Button(tr("复制"), systemImage: "doc.on.doc") { UIPasteboard.general.string = comment.text }
                        if comment.author.id != store.me?.profile.id { Button(tr("举报"), systemImage: "exclamationmark.triangle") { reporting = .init(target: .comment(comment.id), person: comment.author) } }
                        if comment.canDelete { Button(tr("删除"), systemImage: "trash", role: .destructive) { Task { await store.deleteComment(comment, in: post.id) } } }
                    }
                    .accessibilityHint(tr("回复"))
            }
        }
        .font(.subheadline)
        .foregroundStyle(Color.ink)
        .tint(Color.link)
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.row, in: .rect(cornerRadius: 13))
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == Self.scheme, let person = people[url.lastPathComponent] else { return .systemAction }
            open(.person(person))
            return .handled
        })
    }

    private static let scheme = "gymgang-person"
    private var people: [String: MomentPerson] {
        Dictionary((post.likes.names + post.comments.flatMap { [$0.author] + ($0.replyTo.map { [$0] } ?? []) } + post.mentions).map { ($0.id, $0) }) { a, b in a.relation == .none ? b : a }
    }
    private func name(_ person: MomentPerson) -> AttributedString {
        var text = AttributedString(person.shownName)
        text.link = URL(string: "\(Self.scheme)://person/\(person.id)")
        text.font = .subheadline.weight(.semibold)
        text.foregroundColor = .link
        return text
    }
    /// 「北川、阿棠 等 38 人」
    private var likes: AttributedString {
        let names = post.likes.names.prefix(8)
        var text = AttributedString()
        for person in names {
            if !text.characters.isEmpty { text += AttributedString(tr("、")) }
            text += name(person)
        }
        if post.likes.count > names.count { text += AttributedString(names.isEmpty ? tr("\(post.likes.count) 人", "likes") : tr(" 等 \(post.likes.count) 人")) }
        return text
    }
    private func line(_ comment: MomentComment) -> AttributedString {
        var text = name(comment.author)
        if let to = comment.replyTo { text += AttributedString(tr(" 回复 ", "comment")) + name(to) }
        return text + AttributedString(tr("：") + comment.text)
    }
}

/// 文字、照片和训练卡片
struct MomentContent: View {
    let post: MomentPost
    var isCompact = false
    /// 点卡片进详情；空的话卡片不能点
    var open: (() -> Void)?
    let show: (PhotoViewer.Page) -> Void
    @State private var isExpanded = false
    private var isLong: Bool { post.text.count > 160 || post.text.filter(\.isNewline).count > 6 }

    var body: some View {
        VStack(alignment: .leading, spacing: isCompact ? 9 : 14) {
            if !post.text.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text(post.text).font(.body).lineSpacing(3).lineLimit(isLong && !isExpanded ? 6 : nil).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    if isLong { Button(isExpanded ? tr("收起") : tr("全文")) { isExpanded.toggle() }.buttonStyle(.plain).foregroundStyle(Color.link).frame(minHeight: 36) }
                }
            }
            if !post.photos.isEmpty { photos }
            if let card = post.card { MomentCardButton(card: card, isCompact: isCompact, open: open) }
            if !post.mentions.isEmpty { Text(tr("提醒了 \(post.mentions.map(\.shownName).joined(separator: tr("、")))")).font(.footnote).foregroundStyle(Color.ink2) }
        }
        .foregroundStyle(Color.ink)
        .padding(.top, isCompact ? 0 : 10)
    }

    @ViewBuilder private var photos: some View {
        if post.photos.count == 1 {
            let photo = post.photos[0], size = Self.single(photo)
            cell(0, photo.sha).frame(width: size.width, height: size.height).clipShape(.rect(cornerRadius: 10))
        } else {
            // 四张排成两行两列，其余一行三张
            let columns = post.photos.count == 4 ? 2 : 3
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(76), spacing: 4), count: columns), alignment: .leading, spacing: 4) {
                ForEach(Array(post.photos.enumerated()), id: \.offset) { index, photo in cell(index, photo.thumb).frame(width: 76, height: 76).clipShape(.rect(cornerRadius: 6)) }
            }
            .fixedSize()
        }
    }
    private func cell(_ index: Int, _ sha: String) -> some View {
        MomentImageView(source: .photo(post: post.id, sha: sha)).contentShape(.rect).onTapGesture { show(.init(id: index)) }
            .accessibilityElement()
            .accessibilityLabel(tr("照片 \(index + 1)，共 \(post.photos.count) 张"))
            .accessibilityAddTraits([.isImage, .isButton])
    }
    /// 横图宽 190，竖图高 220，比例最多 1.8
    static func single(_ photo: MomentPhoto) -> CGSize {
        let ratio = min(1.8, max(0.56, CGFloat(max(1, photo.w)) / CGFloat(max(1, photo.h))))
        return ratio >= 1 ? CGSize(width: 190, height: 190 / ratio) : CGSize(width: 220 * ratio, height: 220)
    }
}

/// 全屏看照片：左右翻，双指放大，点一下关掉
struct PhotoViewer: View {
    struct Page: Identifiable { let id: Int }
    @Environment(\.dismiss) private var dismiss
    let photos: [MomentPhoto]
    let postID: String
    @State var page: Int

    var body: some View {
        TabView(selection: $page) {
            ForEach(Array(photos.enumerated()), id: \.offset) { index, photo in
                ZoomablePhoto(photo: photo, postID: postID) { dismiss() }.tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .always : .never))
        .background(.black)
        .ignoresSafeArea()
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: { Image(systemName: "xmark").font(.body.weight(.semibold)).foregroundStyle(.white).frame(width: 44, height: 44).background(.white.opacity(0.18), in: .circle) }.buttonStyle(.plain).padding(.trailing, 16).accessibilityLabel(tr("关闭"))
        }
        .statusBarHidden()
    }
}

private struct ZoomablePhoto: View {
    let photo: MomentPhoto
    let postID: String
    let close: () -> Void
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: (scale: CGFloat, anchor: UnitPoint) = (1, .center)

    var body: some View {
        MomentImageView(source: .photo(post: postID, sha: photo.sha), mode: .fit, background: .clear)
            .aspectRatio(CGFloat(max(1, photo.w)) / CGFloat(max(1, photo.h)), contentMode: .fit)
            .scaleEffect(scale)
            .scaleEffect(pinch.scale, anchor: pinch.anchor)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .onTapGesture(count: 2) { withAnimation(.snappy) { scale = scale > 1 ? 1 : 2 } }
            .onTapGesture(perform: close)
            .gesture(MagnifyGesture().updating($pinch) { value, state, _ in state = (min(max(value.magnification, 1), 5), value.startAnchor) })
            .animation(.snappy, value: pinch.scale == 1)
            .accessibilityLabel(tr("照片"))
    }
}

// MARK: 举报

struct MomentReport: Identifiable {
    let id = UUID()
    let target: AccountAPI.Target
    /// 是谁的，举报完可以顺手拉黑
    var person: MomentPerson?
    /// 举报的是 TA 的哪样东西，会写在说明前面
    var subject = ""
}

extension View {
    func momentReport(_ item: Binding<MomentReport?>) -> some View { sheet(item: item) { MomentReportView(report: $0) } }
}

private struct MomentReportView: View {
    @Environment(\.dismiss) private var dismiss
    let report: MomentReport
    @State private var reason = ""
    @State private var text = ""
    @State private var isBusy = false
    @State private var isDone = false
    private var isPerson: Bool { if case .person = report.target { true } else { false } }
    private static var reasons: [(String, String)] { [("spam", tr("广告或骗人")), ("abuse", tr("骂人或骚扰")), ("sexual", tr("色情")), ("violence", tr("暴力或危险")), ("other", tr("其他", "report"))] }

    var body: some View {
        NavigationStack {
            ScrollView {
                if isDone {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(tr("收到了")).font(.title2.bold())
                        Text(isPerson ? tr("我们会尽快查看。不想再看到 TA，可以加入黑名单。") : tr("我们会尽快查看。你不会再看到这条内容。")).foregroundStyle(Color.ink2)
                        if let person = report.person {
                            Button(tr("把\(person.shownName)加入黑名单")) { block(person) }.buttonStyle(.quiet).disabled(isBusy).padding(.top, 10).accessibilityIdentifier("blockAfterReport")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        if !report.subject.isEmpty { Text(report.subject).foregroundStyle(Color.ink2).padding(.horizontal, 6) }
                        RowGroup { ForEach(Self.reasons, id: \.0) { item in RadioRow(title: item.1, isOn: reason == item.0) { reason = item.0 } } }
                        TextField(tr("补充说明（可不填）"), text: $text, axis: .vertical).lineLimit(2...5).padding(16).surface()
                    }
                    .padding(14)
                }
            }
            .pageBackground()
            .safeAreaInset(edge: .bottom) {
                Button(isDone ? tr("好", "done") : tr("提交")) { isDone ? dismiss() : submit() }.buttonStyle(.main).disabled(!isDone && (reason.isEmpty || isBusy)).padding(.horizontal, 20).padding(.vertical, 12).background(Color.page)
            }
            .navigationTitle(tr("举报"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { if !isDone { Button(tr("取消")) { dismiss() } } } }
        }
        .onDisappear { if isDone { MomentStore.shared.dropReported(report.target) } }
    }
    private func submit() {
        isBusy = true
        Task {
            if await MomentStore.shared.report(report.target, reason: reason, text: String([report.subject, text].filter { !$0.isEmpty }.joined(separator: "\n").prefix(300))) { isDone = true } else { dismiss() }
            isBusy = false
        }
    }
}

private extension MomentReportView {
    func block(_ person: MomentPerson) {
        isBusy = true
        Task {
            if await MomentStore.shared.setPerson(person.id, .init(blocked: true)) != nil { dismiss() }
            isBusy = false
        }
    }
}

/// 单选的一行
struct RadioRow: View {
    let title: String
    var detail = ""
    let isOn: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            PlainRow(title: title, detail: detail, height: detail.isEmpty ? 54 : 66) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(isOn ? Color.brand : .sleeve)
            }
            .padding(.horizontal, 16)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: 评论输入

extension View {
    func replyBar(_ reply: Binding<MomentReply?>) -> some View { modifier(ReplyBar(reply: reply)) }
}

private struct ReplyBar: ViewModifier {
    @Binding var reply: MomentReply?
    @State private var text = ""
    @State private var isSending = false
    /// 第一次评论前先问，同意后接着发这一条
    @State private var isAsking = false
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) { if let reply { bar(reply) } }
            .onChange(of: reply) { old, new in
                if new?.postID != old?.postID { text = "" }
                isFocused = new != nil
            }
            // 收起键盘就算不写了；写了一半的先留着
            .onChange(of: isFocused) { if !isFocused, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !isSending { reply = nil } }
            .asksBeforePosting($isAsking, isComment: true) { if let reply { send(reply) } }
    }

    private func bar(_ reply: MomentReply) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(prompt(reply), text: $text, axis: .vertical).lineLimit(1...4).focused($isFocused).padding(.horizontal, 16).padding(.vertical, 11).background(Color.row, in: .rect(cornerRadius: 16)).accessibilityIdentifier("commentField")
            Button(tr("发送")) { send(reply) }.buttonStyle(MainButtonStyle(height: 44)).frame(width: 78).disabled(isSending || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.page)
        .overlay(alignment: .top) { Color.hairline.frame(height: 1) }
        .onAppear { isFocused = true }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
    private func prompt(_ reply: MomentReply) -> String {
        if let comment = reply.comment, comment.author.id != MomentStore.shared.me?.profile.id { return tr("回复\(comment.author.shownName)") }
        return MomentStore.shared.posts[reply.postID].map { $0.author.relation == .me ? tr("评论") : tr("评论\($0.author.shownName)") } ?? tr("评论")
    }
    private func send(_ target: MomentReply) {
        let body = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        guard !body.isEmpty, !isSending else { return }
        guard MomentStore.shared.hasAgreed else { return isAsking = true }
        isSending = true
        // 回复自己的评论就当成普通评论
        let to = target.comment.flatMap { $0.author.id == MomentStore.shared.me?.profile.id ? nil : $0 }
        Task {
            if await MomentStore.shared.comment(target.postID, body, replyTo: to) {
                text = ""
                reply = nil
            }
            isSending = false
        }
    }
}

/// 还没发出去的一条
struct MomentWaitingView: View {
    let item: MomentOutbox.Item
    let open: (MomentRoute) -> Void
    @Binding var composing: MomentCompose?
    var isDetail = false
    private var store: MomentStore { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                if let me = store.me?.person { Avatar(person: me) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(store.me?.person.shownName ?? "").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    Text(status).font(.caption).foregroundStyle(item.failure == nil ? Color.ink2 : .danger).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 8).padding(.top, 6)
            if !item.text.isEmpty { Text(item.text).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8) }
            if !item.photos.isEmpty { HStack(spacing: 4) { ForEach(item.photos.prefix(3), id: \.sha) { photo in MomentImageView(source: MomentOutbox.photoFile(photo.thumb).map { .local($0) } ?? .photo(post: item.postID, sha: photo.thumb)).frame(width: 76, height: 76).clipShape(.rect(cornerRadius: 8)) } }.padding(.horizontal, 8) }
            if let card = item.card {
                MomentCardButton(card: card, open: isDetail ? nil : { open(.post(item.postID)) })
                if isDetail { MomentDetail(card: card, open: open) }
            }
            HStack(spacing: 12) {
                if item.failure != nil { Button(tr("重试")) { store.outbox.retry(item.id) }.frame(minWidth: 44, minHeight: 44) }
                Button(tr("编辑")) { composing = MomentCompose(item) }.frame(minWidth: 44, minHeight: 44)
                Button(tr("删除")) { withAnimation { store.delete(item.postID) } }.frame(minWidth: 44, minHeight: 44)
            }
            .font(.subheadline)
            .buttonStyle(.plain)
            .foregroundStyle(Color.link)
            .padding(.horizontal, 6)
        }
        .tray()
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("waitingMoment")
    }

    private var status: String {
        if let failure = item.failure { return tr("没发出去：\(AccountError(code: failure).localizedDescription)") }
        return tr("联网后发出")
    }
}
