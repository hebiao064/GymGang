import SwiftUI

/// 海报配色。标题直接写在底色上，明细放在内容板上。
struct PosterPalette: Identifiable, Equatable {
    let id: String
    let title: String
    let colors: [Color]
    /// 底色上的文字颜色
    let ink: Color
    let panel: Color
    /// 内容板是不是深色，决定里面的文字和肌群图
    let isDark: Bool

    static let all = [
        PosterPalette(id: "white", title: trKey("云白"), colors: [Color(white: 0.96), Color(white: 0.92)], ink: .black, panel: .white, isDark: false),
        PosterPalette(id: "black", title: trKey("墨黑"), colors: [Color(white: 0.11), Color(white: 0.04)], ink: .white, panel: Color(white: 0.16), isDark: true),
        PosterPalette(id: "blue", title: trKey("海蓝"), colors: [Color(red: 0.10, green: 0.42, blue: 0.93), Color(red: 0.05, green: 0.22, blue: 0.62)], ink: .white, panel: .white, isDark: false),
        PosterPalette(id: "sunset", title: trKey("暮橙"), colors: [Color(red: 0.86, green: 0.33, blue: 0.10), Color(red: 0.66, green: 0.12, blue: 0.27)], ink: .white, panel: .white, isDark: false),
        PosterPalette(id: "green", title: trKey("松绿"), colors: [Color(red: 0.05, green: 0.42, blue: 0.34), Color(red: 0.03, green: 0.24, blue: 0.23)], ink: .white, panel: .white, isDark: false),
        PosterPalette(id: "night", title: trKey("夜紫"), colors: [Color(red: 0.23, green: 0.15, blue: 0.45), Color(red: 0.07, green: 0.05, blue: 0.18)], ink: .white, panel: Color(red: 0.19, green: 0.15, blue: 0.32), isDark: true),
    ]
    static func named(_ id: String) -> PosterPalette { all.first { $0.id == id } ?? all[0] }

    var background: LinearGradient { LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom) }
}

/// 海报本体。字号固定，不跟随系统字体大小。
struct PosterCanvas: View {
    static let width: CGFloat = 390
    static let cardHeight: CGFloat = 520
    private static let rowHeight: CGFloat = 28
    private static let roomyRowHeight: CGFloat = 48

    let data: PosterData
    let options: PosterOptions
    let palette: PosterPalette
    let unit: WeightUnit

    private var showsMuscles: Bool { options.showsMuscles && !data.muscles.isEmpty }
    private var showsRows: Bool { options.showsDetail && !data.rows.isEmpty }

    var body: some View {
        Group { if options.layout == .long { long } else { card } }
            .background(palette.background)
            .environment(\.colorScheme, palette.isDark ? .dark : .light)
    }

    // MARK: 长图

    private var long: some View {
        VStack(alignment: .leading, spacing: 18) {
            header(titleLines: 3)
            tiles
            if showsMuscles {
                MuscleMapView(intensity: data.muscles).frame(height: 230).frame(maxWidth: .infinity).panel(palette)
            }
            if showsRows {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(data.rows.enumerated()), id: \.offset) { i, row in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(i + 1)").font(.system(size: 13, weight: .bold).monospacedDigit()).foregroundStyle(.secondary).frame(width: 20, alignment: .leading)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(row.name).font(.system(size: 16, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(tr("\(row.sets) 组")).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize()
                                }
                                Text(row.detail).font(.system(size: 13)).foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .foregroundStyle(.primary)
                .panel(palette)
            }
            footer
        }
        .padding(22)
        .frame(width: Self.width)
    }

    // MARK: 竖版，高度固定

    private var card: some View {
        VStack(alignment: .leading, spacing: 16) {
            header(titleLines: 2)
            if showsRows || showsMuscles { tiles }
            GeometryReader { geo in
                if !showsRows, !showsMuscles {
                    largeStats.frame(maxHeight: .infinity, alignment: .center)
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        if showsRows { rows(height: geo.size.height - 28) }
                        if showsMuscles {
                            MuscleMapView(intensity: data.muscles).frame(maxWidth: showsRows ? 140 : .infinity, maxHeight: .infinity, alignment: showsRows ? .top : .center)
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .panel(palette, padding: 14)
                }
            }
            footer
        }
        .padding(22)
        .frame(width: Self.width, height: Self.cardHeight)
        .clipped()
    }

    /// 动作少时每个动作多显示一行最好成绩，填满内容板
    private func rows(height: CGFloat) -> some View {
        let count = PosterData.visibleCount(total: data.rows.count, capacity: Int(height / Self.rowHeight))
        let isRoomy = CGFloat(data.rows.count) * Self.roomyRowHeight <= height
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(data.rows.prefix(count).enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(row.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(tr("\(row.sets) 组")).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize()
                    }
                    if isRoomy { Text(row.best).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                }
                .frame(height: isRoomy ? Self.roomyRowHeight : Self.rowHeight)
            }
            if count < data.rows.count {
                Text(tr("还有 \(data.rows.count - count) 个动作")).font(.system(size: 13)).foregroundStyle(.secondary).frame(height: Self.rowHeight)
            }
        }
        .foregroundStyle(.primary)
    }

    // MARK: 公用

    private func header(titleLines: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(HistoryText.fullDay(data.date)).font(.system(size: 14, weight: .medium)).opacity(0.75)
            Text(data.title).font(.system(size: 30, weight: .bold)).lineLimit(titleLines).minimumScaleFactor(0.6)
        }
        .foregroundStyle(palette.ink)
    }

    private var stats: [(label: String, value: String)] {
        var list: [(String, String)] = []
        if options.showsDuration { list.append((tr("时长"), HistoryText.hours(data.duration))) }
        if options.showsVolume, data.volumeKg > 0 { list.append((tr("容量"), unit.volume(data.volumeKg))) }
        return list + [(tr("完成", "sets"), tr("\(data.sets) 组"))]
    }

    private var tiles: some View {
        HStack(spacing: 12) {
            ForEach(stats, id: \.label) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.value).font(.system(size: 21, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).frame(height: 26)
                    Text(item.label).font(.system(size: 12)).opacity(0.75)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(palette.ink)
    }

    /// 明细和肌群图都不显示时，用大字填满版面
    private var largeStats: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(stats, id: \.label) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.label).font(.system(size: 15)).opacity(0.75)
                    Text(item.value).font(.system(size: 46, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                }
            }
        }
        .foregroundStyle(palette.ink)
    }

    private var footer: some View {
        HStack {
            if !options.nickname.isEmpty { Text(options.nickname).lineLimit(1) }
            Spacer(minLength: 12)
            Text(AboutView.appName).fixedSize()
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(palette.ink)
        .opacity(0.75)
    }
}

private extension View {
    func panel(_ palette: PosterPalette, padding: CGFloat = 18) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading).background(palette.panel, in: .rect(cornerRadius: 18))
    }
}
