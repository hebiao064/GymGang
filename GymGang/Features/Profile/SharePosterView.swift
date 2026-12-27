import SwiftUI

/// 训练分享海报
struct SharePosterView: View {
    private struct Request: Equatable { var options: PosterOptions; var palette: String; var unit: WeightUnit; var isReady: Bool }

    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage(Pref.nickname) private var nickname = ""
    @AppStorage("poster.palette") private var paletteID = PosterPalette.all[0].id
    @AppStorage("poster.layout") private var layout = PosterLayout.long
    @AppStorage("poster.volume") private var showsVolume = true
    @AppStorage("poster.duration") private var showsDuration = true
    @AppStorage("poster.detail") private var showsDetail = true
    @AppStorage("poster.muscles") private var showsMuscles = true
    let workout: Workout
    @State private var session: HistorySession?
    @State private var image: UIImage?
    @State private var isFailed = false

    private var options: PosterOptions {
        PosterOptions(layout: layout, showsVolume: showsVolume, showsDuration: showsDuration, showsDetail: showsDetail, showsMuscles: showsMuscles, nickname: nickname)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(maxWidth: 420)
                            .clipShape(.rect(cornerRadius: 14))
                            .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                            .padding(20)
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel(tr("海报预览"))
                    }
                }
                .overlay {
                    if isFailed {
                        ContentUnavailableView(tr("图片生成失败"), systemImage: "photo.badge.exclamationmark", description: Text(tr("请关闭后重试")))
                    } else if image == nil {
                        ProgressView()
                    }
                }
                controls
                ImageShareBar(image: image)
            }
            .pageBackground()
            .navigationTitle(tr("分享海报"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("关闭")) { dismiss() } } }
            .onAppear { if session == nil { session = HistorySession(workout) } }
            .task(id: Request(options: options, palette: paletteID, unit: unit, isReady: session != nil)) { await render() }
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Picker(tr("版式"), selection: $layout) { ForEach(PosterLayout.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented)
                Menu {
                    Toggle(tr("容量"), isOn: $showsVolume)
                    Toggle(tr("时长"), isOn: $showsDuration)
                    Toggle(tr("动作明细"), isOn: $showsDetail)
                    Toggle(tr("肌群图"), isOn: $showsMuscles)
                } label: {
                    Label(tr("显示内容"), systemImage: "slider.horizontal.3").font(.subheadline).frame(minHeight: 44).contentShape(.rect)
                }
                .menuActionDismissBehavior(.disabled)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 6) { ForEach(PosterPalette.all) { swatch($0) } }
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal)
        .padding(.top, 10)
        .background(.bar)
    }

    private func swatch(_ palette: PosterPalette) -> some View {
        let on = palette.id == paletteID
        return Button { paletteID = palette.id } label: {
            VStack(spacing: 4) {
                Circle().fill(palette.background).frame(width: 34, height: 34)
                    .overlay { Circle().strokeBorder(Color(.separator)) }
                    .padding(4)
                    .overlay { if on { Circle().strokeBorder(Color.accentColor, lineWidth: 2.5) } }
                Text(trName(palette.title)).font(.caption2.weight(on ? .semibold : .regular)).foregroundStyle(on ? .primary : .secondary)
            }
            .frame(minWidth: 52, minHeight: 60)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("配色：\(trName(palette.title))"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func render() async {
        guard let session else { return }
        // 连续切换选项时只渲染最后一次
        if image != nil { try? await Task.sleep(for: .milliseconds(80)) }
        guard !Task.isCancelled else { return }
        let palette = PosterPalette.named(paletteID)
        image = ImageExport.render(PosterCanvas(data: PosterData(session, unit: unit), options: options, palette: palette, unit: unit), dark: palette.isDark)
        isFailed = image == nil
    }
}
