import SwiftData
import SwiftUI

/// 一条记录：回放、曲线、每次动作的数据
struct LiftVideoDetailView: View {
    let video: LiftVideo
    /// 刚新建时直接进入标定
    let startsAnalyzing: Bool
    /// 用户确认删除后调用；真正的删除由上一页在本页退出后执行
    let onDelete: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @State private var content = Content.loading
    @State private var player: LiftPlayer?
    @State private var options = LiftOverlayOptions()
    @State private var hasStarted = false
    @State private var sheet: Sheet?
    @State private var isAnalyzing = false
    @State private var asksReanalyze = false
    @State private var asksDelete = false

    private enum Content {
        case loading, none, broken
        case ready(LiftOverlay)
    }
    private enum Sheet: String, Identifiable {
        case info, export
        var id: String { rawValue }
    }

    private var hasFile: Bool { LiftFiles.exists(video.fileName) }
    private var overlay: LiftOverlay? { if case .ready(let o) = content { o } else { nil } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                switch content {
                case .loading: ProgressView().frame(maxWidth: .infinity).padding(.vertical, 60)
                case .none: notAnalyzed(tr("还没有分析"), tr("标出杠铃片的位置后，就能得到轨迹、速度和每次动作的数据。"))
                case .broken: notAnalyzed(tr("分析结果读不出来"), tr("数据可能已损坏，可以重新分析，视频不受影响。"))
                case .ready(let overlay): result(overlay)
                }
            }
            .padding()
        }
        .pageBackground()
        .navigationTitle(video.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .task(id: video.resultData) { await load() }
        .onAppear { player?.attach() }
        .onDisappear { player?.detach() }
        .sheet(item: $sheet) { item in
            switch item {
            case .info: LiftEditInfoSheet(video: video)
            case .export: if let overlay { LiftExportSheet(fileName: video.fileName, overlay: overlay, title: video.displayName, detail: detail) }
            }
        }
        .fullScreenCover(isPresented: $isAnalyzing) { LiftAnalyzeView(video: video) }
        .confirmationDialog(tr("重新分析？"), isPresented: $asksReanalyze, titleVisibility: .visible) {
            Button(tr("重新分析")) { analyze() }
        } message: { Text(tr("新的分析完成后会替换现在的结果。中途取消不受影响。")) }
        .confirmationDialog(tr("删除这条分析？"), isPresented: $asksDelete, titleVisibility: .visible) {
            Button(tr("删除记录和视频"), role: .destructive) {
                onDelete()
                dismiss()
            }
        } message: { Text(tr("App 里保存的这段视频会一起删除，相册里的原视频不受影响。")) }
    }

    private var detail: String {
        [video.weightKg > 0 ? unit.text(video.weightKg) : nil, LiftFormat.date(video.date)].compactMap { $0 }.joined(separator: " · ")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(video.displayName).font(.title2.bold())
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu(tr("更多"), systemImage: "ellipsis.circle") {
                if overlay != nil, hasFile {
                    Button(tr("导出视频"), systemImage: "square.and.arrow.up") { player?.pause(); sheet = .export }
                    Button(tr("重新分析"), systemImage: "scope") { asksReanalyze = true }
                }
                Button(tr("修改信息"), systemImage: "pencil") { player?.pause(); sheet = .info }
                Button(tr("删除"), systemImage: "trash", role: .destructive) { player?.pause(); asksDelete = true }
            }
        }
    }

    private func notAnalyzed(_ title: String, _ message: String) -> some View {
        VStack(spacing: 14) {
            LiftThumbnail(fileName: video.fileName)
                .frame(width: 150, height: 200)
                .clipShape(.rect(cornerRadius: 14))
            Text(title).font(.headline)
            Text(hasFile ? message : tr("视频文件不在这台设备上，无法分析。")).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if hasFile {
                Button(action: analyze) { Text(tr("开始分析")).frame(minWidth: 140, minHeight: 32) }.buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .card()
    }

    @ViewBuilder private func result(_ overlay: LiftOverlay) -> some View {
        if let lostAt = overlay.analysis.lostAt {
            Label(tr("\(LiftFormat.clock(lostAt)) 之后没有追踪到杠铃片，以下数据只包含之前的部分。"), systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.orange)
                .card(padding: 12)
        }
        if let player {
            LiftPlaybackView(player: player, overlay: overlay, options: $options)
        } else if !hasFile {
            Label(tr("视频文件不在这台设备上，只能查看数据。"), systemImage: "video.slash").font(.subheadline).foregroundStyle(.secondary).card(padding: 12)
        }
        LiftSpeedCard(overlay: overlay, player: player)
        LiftSetCard(summary: overlay.report.summary)
        LiftRepTable(reps: overlay.report.reps, onSelect: { player?.seek(to: $0.start) }, onToggle: toggleIgnored)
        if overlay.analysis.poses.contains(where: { !LiftMath.angles($0, left: overlay.analysis.usesLeftSide, aspect: overlay.analysis.aspect).isEmpty }) {
            LiftAngleCard(overlay: overlay, player: player)
        }
        Text(tr("距离按 \(Int(overlay.analysis.calibration.plateMM)) mm 的杠铃片换算。镜头没有正对侧面、手机晃动或圆圈没贴合片沿，都会让结果有偏差。"))
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    // MARK: 数据

    private func load() async {
        let data = video.resultData
        if data.isEmpty {
            content = .none
            if startsAnalyzing, !hasStarted, hasFile {
                hasStarted = true
                // 等页面推入完成再弹出，否则可能弹不出来
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { isAnalyzing = true }
            }
            return
        }
        let overlay = await Task.detached(priority: .userInitiated) {
            LiftAnalysis.decode(data).map { LiftOverlay(analysis: $0, report: LiftMath.report($0)) }
        }.value
        guard !Task.isCancelled else { return }
        guard let overlay else { content = .broken; return }
        content = .ready(overlay)
        if player == nil, hasFile, let info = try? await LiftVideoInfo.load(LiftFiles.url(video.fileName)), !Task.isCancelled {
            let made = LiftPlayer(url: LiftFiles.url(video.fileName), duration: info.duration)
            made.attach()
            made.seek(to: overlay.report.curve.first?.t ?? 0)
            player = made
        }
    }

    private func analyze() {
        player?.pause()
        isAnalyzing = true
    }

    private func toggleIgnored(_ rep: LiftMath.Rep) {
        guard var analysis = overlay?.analysis else { return }
        if rep.isIgnored { analysis.ignored.removeAll { abs($0 - rep.id) < 0.25 } } else { analysis.ignored.append(rep.id) }
        let report = LiftMath.report(analysis)
        analysis.summary = report.summary
        guard (try? LiftVideoService.save(analysis, to: video, in: context)) != nil else { return }
        content = .ready(LiftOverlay(analysis: analysis, report: report))
    }
}

/// 视频 + 叠加层 + 控制按钮
private struct LiftPlaybackView: View {
    let player: LiftPlayer
    let overlay: LiftOverlay
    @Binding var options: LiftOverlayOptions

    var body: some View {
        let hasPose = !overlay.analysis.poses.isEmpty
        VStack(spacing: 8) {
            LiftPlayerSurface(player: player.player)
                .overlay { LiftOverlayCanvas(player: player, overlay: overlay, options: options).allowsHitTesting(false) }
                .aspectRatio(overlay.analysis.aspect, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 14))
                .frame(maxWidth: .infinity)
                // 竖屏视频限制高度，让曲线能同时露出来
                .frame(height: overlay.analysis.aspect < 0.9 ? 420 : nil)
                .contentShape(.rect)
                .onTapGesture { player.toggle() }
                .accessibilityElement()
                .accessibilityLabel(tr("训练视频"))
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(tr("轻点两下播放或暂停"))
                .accessibilityAction { player.toggle() }
            HStack(spacing: 0) {
                Menu {
                    Picker(tr("播放速度"), selection: Binding { player.rate } set: { player.setRate($0) }) {
                        ForEach([1, 0.5, 0.25, 0.125] as [Float], id: \.self) { Text(Self.rateText($0)).tag($0) }
                    }
                } label: {
                    Text(Self.rateText(player.rate)).font(.subheadline.weight(.semibold).monospacedDigit()).frame(minWidth: 52, minHeight: 44)
                }
                .accessibilityLabel(tr("播放速度"))
                .accessibilityValue(Self.rateText(player.rate))
                Spacer(minLength: 0)
                control(tr("上一帧"), "backward.frame.fill") { player.step(-1, fps: overlay.analysis.fps) }.buttonRepeatBehavior(.enabled)
                control(player.isPlaying ? tr("暂停") : tr("播放"), player.isPlaying ? "pause.fill" : "play.fill", large: true) { player.toggle() }
                control(tr("下一帧"), "forward.frame.fill") { player.step(1, fps: overlay.analysis.fps) }.buttonRepeatBehavior(.enabled)
                Spacer(minLength: 0)
                Menu {
                    Toggle(tr("轨迹"), isOn: $options.path)
                    Toggle(tr("实时速度"), isOn: $options.speed)
                    if hasPose {
                        Toggle(tr("骨架"), isOn: $options.skeleton)
                        Toggle(tr("关节角度"), isOn: $options.angles)
                    }
                } label: {
                    Label(tr("叠加内容"), systemImage: "square.3.layers.3d").labelStyle(.iconOnly).frame(minWidth: 52, minHeight: 44)
                }
                .menuActionDismissBehavior(.disabled)
            }
            if options.path {
                Text(tr("轨迹：蓝色为上升，白色为下放")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .card(padding: 12)
    }

    static func rateText(_ rate: Float) -> String { "\(rate.formatted(.number.precision(.fractionLength(0...3)).locale(.app)))×" }

    private func control(_ title: String, _ icon: String, large: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(large ? .title : .title3).frame(width: 60, height: 48).contentShape(.rect)
        }
        .accessibilityLabel(title)
    }
}

/// 单独一个视图读取播放时间，避免整页随每一帧刷新
private struct LiftOverlayCanvas: View {
    let player: LiftPlayer
    let overlay: LiftOverlay
    let options: LiftOverlayOptions

    var body: some View {
        let time = player.time
        Canvas { context, size in
            context.withCGContext { overlay.draw(in: $0, size: size, at: time, options: options) }
        }
    }
}

/// 整组数据
private struct LiftSetCard: View {
    let summary: LiftSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(tr("整组"))
            if summary.reps == 0 {
                Text(tr("没有识别到完整的动作。上升行程小于 5 cm，或整组只拍到一半时会识别不出来。")).font(.subheadline).foregroundStyle(.secondary)
            } else {
                Grid(horizontalSpacing: 8, verticalSpacing: 14) {
                    GridRow {
                        StatTile(value: "\(summary.reps)", label: tr("次数"))
                        StatTile(value: LiftFormat.speed(summary.meanVelocity), label: tr("平均速度 m/s"))
                    }
                    GridRow {
                        StatTile(value: LiftFormat.speed(summary.bestVelocity), label: tr("最快一次 m/s"))
                        StatTile(value: LiftFormat.percent(summary.velocityLoss), label: tr("速度损失"))
                    }
                }
                Text(tr("速度取每次上升阶段的平均值；速度损失是最快一次到最后一次的下降幅度，越大说明越接近力竭。")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

/// 每次动作的表格
private struct LiftRepTable: View {
    let reps: [LiftMath.Rep]
    let onSelect: (LiftMath.Rep) -> Void
    let onToggle: (LiftMath.Rep) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var cell = 48

    private static var columns: [(String, String)] { [(tr("次", "rep"), ""), (tr("行程"), "cm"), (tr("均速"), "m/s"), (tr("峰速"), "m/s"), (tr("离心"), tr("秒")), (tr("间隔"), tr("秒")), (tr("偏移"), "cm")] }

    var body: some View {
        if !reps.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(tr("每次动作"))
                if typeSize > .xLarge {
                    ScrollView(.horizontal) { rows.frame(width: cell * Double(Self.columns.count)) }
                } else { rows }
                Text(tr("点一行跳到那一次，长按可以设为不计入。行程、均速、峰速只看上升阶段；离心是下放用时；间隔是与上一次之间的停顿；偏移是上升时离起点竖直线最远的水平距离。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .card()
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Self.columns, id: \.0) { title, unit in
                    VStack(spacing: 1) {
                        Text(title).font(.caption)
                        Text(unit.isEmpty ? " " : unit).font(.caption2)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 4)
            .accessibilityHidden(true)
            ForEach(reps) { rep in
                Divider()
                row(rep, number: reps.prefix { $0.id <= rep.id }.filter { !$0.isIgnored }.count)
            }
        }
    }

    private func row(_ rep: LiftMath.Rep, number: Int) -> some View {
        let values = [LiftFormat.cm(rep.travel), LiftFormat.speed(rep.meanVelocity), LiftFormat.speed(rep.peakVelocity),
                      LiftFormat.seconds(rep.eccentricTime), LiftFormat.seconds(rep.gap), LiftFormat.cm(rep.drift)]
        let toggleTitle = rep.isIgnored ? tr("计入统计") : tr("不计入统计")
        return Button { onSelect(rep) } label: {
            HStack(spacing: 0) {
                Text(rep.isIgnored ? tr("不计") : "\(number)").fontWeight(.semibold).frame(maxWidth: .infinity)
                ForEach(values.indices, id: \.self) { Text(values[$0]).frame(maxWidth: .infinity) }
            }
            .font(.subheadline.monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(rep.isIgnored ? .secondary : .primary)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu { Button(toggleTitle, systemImage: rep.isIgnored ? "checkmark.circle" : "minus.circle") { onToggle(rep) } }
        .accessibilityLabel((rep.isIgnored ? tr("不计入的一次，") : tr("第 \(number) 次，"))
            + tr("行程 \(values[0]) 厘米，平均速度 \(values[1]) 米每秒，峰值 \(values[2])，离心 \(values[3]) 秒，间隔 \(values[4]) 秒，横向偏移 \(values[5]) 厘米"))
        .accessibilityHint(tr("跳到这一次"))
        .accessibilityAction(named: toggleTitle) { onToggle(rep) }
    }
}

/// 当前画面的关节角度
private struct LiftAngleCard: View {
    let overlay: LiftOverlay
    let player: LiftPlayer?

    var body: some View {
        let analysis = overlay.analysis
        // 没有视频时显示第一次动作最低点的角度
        let time = player?.time ?? overlay.report.counted.first?.up.lowerBound ?? analysis.poses.first?.t ?? 0
        let angles = LiftMath.pose(at: time, in: analysis.poses).map { LiftMath.angles($0, left: analysis.usesLeftSide, aspect: analysis.aspect) } ?? LiftMath.Angles()
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(tr("关节角度")) { Text(LiftFormat.clock(time)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
            HStack(spacing: 4) {
                StatTile(value: Self.text(angles.knee), label: tr("膝"))
                StatTile(value: Self.text(angles.hip), label: tr("髋"))
                StatTile(value: Self.text(angles.shoulder), label: tr("肩", "joint"))
                StatTile(value: Self.text(angles.elbow), label: tr("肘"))
            }
            Text(tr("由画面里的\(analysis.usesLeftSide ? tr("左", "inline") : tr("右", "inline"))侧身体做二维估算，不是真实的三维角度，拍摄角度不同结果也会不同。看不清的关节显示「—」。"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    private static func text(_ angle: Double?) -> String { angle.map { "\(Int($0.rounded()))°" } ?? "—" }
}
