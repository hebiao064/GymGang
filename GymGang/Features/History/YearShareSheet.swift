import SwiftUI

/// 把年报存成图片并分享
struct YearShareSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let report: YearReport
    let page: YearPage
    @State private var isWhole = false
    @State private var image: UIImage?
    @State private var isFailed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .clipShape(.rect(cornerRadius: 18))
                        .shadow(color: .black.opacity(0.1), radius: 10, y: 4)
                        .padding()
                        .accessibilityLabel(isWhole ? tr("完整年报图片") : tr("\(page.title)图片"))
                }
            }
            .overlay {
                if isFailed {
                    ContentUnavailableView(tr("图片生成失败"), systemImage: "photo.badge.exclamationmark", description: Text(tr("请关闭后重试")))
                } else if image == nil {
                    ProgressView()
                }
            }
            .pageBackground()
            .safeAreaInset(edge: .top) {
                Picker(tr("内容"), selection: $isWhole) {
                    Text(tr("当前页")).tag(false)
                    Text(tr("完整年报")).tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(.bar)
            }
            .navigationTitle(tr("分享年报"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("关闭")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if let image {
                        let picture = Image(uiImage: image)
                        ShareLink(item: picture, preview: SharePreview(tr("\(String(report.year)) 年度训练回顾"), image: picture))
                    }
                }
            }
            .task(id: isWhole) {
                image = nil
                isFailed = false
                // 先让加载状态显示出来，再在主线程生成图片
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                image = render()
                isFailed = image == nil
            }
        }
    }

    @MainActor
    private func render() -> UIImage? {
        let poster = YearPoster(report: report, pages: isWhole ? YearPage.allCases : [page])
            .frame(width: 390)
            .environment(\.colorScheme, scheme)
            .environment(\.locale, .app)
            .environment(\.dynamicTypeSize, .large)
        let renderer = ImageRenderer(content: poster)
        // 长图用 2 倍，避免占用过多内存
        renderer.scale = isWhole ? 2 : 3
        guard let raw = renderer.uiImage else { return nil }
        // 内容高度常常不是整数，直接输出会在上下边缘留一条黑线，所以垫一层底色
        let format = UIGraphicsImageRendererFormat()
        format.scale = renderer.scale
        format.opaque = true
        let background = UIColor.systemGroupedBackground.resolvedColor(with: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light))
        return UIGraphicsImageRenderer(size: raw.size, format: format).image { context in
            background.setFill()
            context.fill(CGRect(origin: .zero, size: raw.size))
            raw.draw(at: .zero)
        }
    }
}

private struct YearPoster: View {
    let report: YearReport
    let pages: [YearPage]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(pages) { page in
                YearPageContent(report: report, page: page, isInteractive: false)
                    .padding(20)
                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
            }
            Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "")
                .font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
        .padding(16)
        .background(Color(.systemGroupedBackground))
    }
}
