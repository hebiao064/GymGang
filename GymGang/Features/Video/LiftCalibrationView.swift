import SwiftUI

/// 标定：把圆圈对准杠铃片，设定片径和分析片段
struct LiftCalibrationView: View {
    let info: LiftVideoInfo
    /// 从丢失处继续时只需重新对准，比例尺和片段沿用之前的
    let isResuming: Bool
    @Binding var calibration: LiftCalibration
    @Binding var withPose: Bool
    let onStart: () -> Void

    @State private var frame: CGImage?
    @State private var frameFailed = false
    /// 拖动时间滑块时正在看的时刻
    @State private var shownTime: Double
    @State private var candidates: [LiftCircleFinder.Circle] = []
    @State private var index: Int?
    @State private var isDetecting = false
    /// 用户动过圆圈后，不再用自动结果覆盖
    @State private var isManual: Bool
    @State private var moveStart: LiftCalibration?
    @State private var resizeStart: LiftCalibration?
    @Environment(\.dynamicTypeSize) private var typeSize

    static let radiusRange = 0.02...0.48

    init(info: LiftVideoInfo, calibration: Binding<LiftCalibration>, withPose: Binding<Bool>, isResuming: Bool, keepsCircle: Bool, onStart: @escaping () -> Void) {
        self.info = info
        self.isResuming = isResuming
        _calibration = calibration
        _withPose = withPose
        self.onStart = onStart
        _shownTime = State(initialValue: calibration.wrappedValue.start)
        _isManual = State(initialValue: keepsCircle)
    }

    private var end: Double { calibration.end > 0 ? min(calibration.end, info.duration) : info.duration }
    private var isPlateValid: Bool { (100...1000).contains(calibration.plateMM) }
    private var showsCircle: Bool { abs(shownTime - calibration.start) < 0.001 }

    var body: some View {
        VStack(spacing: 0) {
            stage
            ScrollView {
                controls.padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .frame(maxHeight: typeSize.isAccessibilitySize ? 360 : 300)
            .background(Color(.systemGroupedBackground))
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: onStart) {
                Text(isResuming ? tr("从这里继续追踪") : tr("开始分析")).font(.headline).frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .disabled(frame == nil || !isPlateValid || end - calibration.start < 0.5)
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(.bar)
        }
        .task(id: shownTime) { await loadFrame() }
        .task(id: calibration.start) { await detect() }
    }

    // MARK: 画面

    private var stage: some View {
        GeometryReader { geo in
            let size = fitted(in: geo.size)
            ZStack {
                if let frame {
                    Image(decorative: frame, scale: 1).resizable()
                } else if frameFailed {
                    ContentUnavailableView(tr("这一刻的画面读不出来"), systemImage: "exclamationmark.triangle", description: Text(tr("换个开始时间试试")))
                        .environment(\.colorScheme, .dark)
                } else {
                    ProgressView().tint(.white)
                }
                if frame != nil, showsCircle { circles(size) }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(.rect)
            .gesture(moveGesture(size).simultaneously(with: pinchGesture))
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .frame(minHeight: 200, maxHeight: .infinity)
        .background(.black)
        .clipped()
        .accessibilityElement()
        .accessibilityLabel(tr("视频画面"))
        .accessibilityValue(tr("圆圈中心在横向 \(Int(calibration.x * 100))%、纵向 \(Int(calibration.y * 100))% 处"))
        .accessibilityHint(tr("用下方的大小滑块和微调按钮调整圆圈"))
    }

    private func fitted(in area: CGSize) -> CGSize {
        let k = min(area.width / info.aspect, area.height)
        return CGSize(width: max(1, k * info.aspect), height: max(1, k))
    }

    private func circles(_ size: CGSize) -> some View {
        let radius = calibration.radius * size.width
        return ZStack {
            ForEach(candidates.indices.filter { $0 != index }, id: \.self) { i in
                let c = candidates[i]
                Circle()
                    .stroke(.white.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .frame(width: c.radius * size.width * 2, height: c.radius * size.width * 2)
                    .position(x: c.x * size.width, y: c.y * size.height)
            }
            Circle()
                .stroke(.black.opacity(0.5), lineWidth: 5)
                .overlay { Circle().stroke(Color.accentColor, lineWidth: 3) }
                .overlay { Image(systemName: "plus").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).shadow(radius: 2) }
                .frame(width: radius * 2, height: radius * 2)
                .position(x: calibration.x * size.width, y: calibration.y * size.height)
            // 右侧手柄调大小
            Circle()
                .fill(Color.accentColor)
                .stroke(.white, lineWidth: 2)
                .frame(width: 20, height: 20)
                .frame(width: 44, height: 44)
                .contentShape(.circle)
                .gesture(resizeGesture(size))
                .position(x: calibration.x * size.width + radius, y: calibration.y * size.height)
        }
    }

    /// 拖动画面任意位置都是相对移动，手指不会挡住杠铃片
    private func moveGesture(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard showsCircle else { return }
                let from = moveStart ?? calibration
                moveStart = from
                adjust { c in
                    c.x = from.x + value.translation.width / size.width
                    c.y = from.y + value.translation.height / size.height
                }
            }
            .onEnded { _ in moveStart = nil }
    }

    private func resizeGesture(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let from = resizeStart ?? calibration
                resizeStart = from
                adjust { $0.radius = from.radius + value.translation.width / size.width }
            }
            .onEnded { _ in resizeStart = nil }
    }

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard showsCircle else { return }
                let from = resizeStart ?? calibration
                resizeStart = from
                adjust { $0.radius = from.radius * value.magnification }
            }
            .onEnded { _ in resizeStart = nil }
    }

    private func adjust(_ change: (inout LiftCalibration) -> Void) {
        var c = calibration
        change(&c)
        c.x = min(max(c.x, 0), 1)
        c.y = min(max(c.y, 0), 1)
        c.radius = min(max(c.radius, Self.radiusRange.lowerBound), Self.radiusRange.upperBound)
        calibration = c
        isManual = true
        index = nil
    }

    // MARK: 控制

    private var controls: some View {
        VStack(alignment: .leading, spacing: 16) {
            candidateRow
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("圆圈大小")).font(.subheadline)
                Slider(value: Binding { calibration.radius } set: { r in adjust { $0.radius = r } }, in: Self.radiusRange) { Text(tr("圆圈大小")) }
            }
            HStack(spacing: 8) {
                Text(tr("微调位置")).font(.subheadline)
                Spacer(minLength: 0)
                nudge(tr("左移"), "arrow.left", -1, 0)
                nudge(tr("上移"), "arrow.up", 0, -1)
                nudge(tr("下移"), "arrow.down", 0, 1)
                nudge(tr("右移"), "arrow.right", 1, 0)
            }
            if !isResuming {
                Divider()
                plateRow
                Divider()
                timeSlider(tr("开始"), value: Binding { calibration.start } set: { calibration.start = max(0, min($0, end - 0.5)) }, returnsToStart: false)
                timeSlider(tr("结束"), value: Binding { end } set: { calibration.end = max($0, calibration.start + 0.5) }, returnsToStart: true)
            } else {
                Divider()
                timeSlider(tr("继续位置"), value: Binding { calibration.start } set: { calibration.start = max(0, min($0, end - 0.5)) }, returnsToStart: false)
            }
            Divider()
            Toggle(isOn: $withPose) {
                Text(tr("识别人体姿态")).font(.subheadline)
                Text(tr("估算膝、髋、肩、肘的角度，会慢一些")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(tr("完成")) { TrainingKeyboard.hide() }
            }
        }
    }

    @ViewBuilder private var candidateRow: some View {
        if isDetecting {
            HStack(spacing: 10) {
                ProgressView()
                Text(tr("正在找杠铃片")).font(.subheadline)
            }
            .frame(minHeight: 44)
        } else if candidates.isEmpty {
            Text(tr("没有自动找到杠铃片。拖动画面移动圆圈，拖右侧圆点或双指缩放调整大小，让圆圈贴合杠铃片外沿。")).font(.subheadline)
        } else {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(index.map { tr("候选 \($0 + 1) / \(candidates.count)") } ?? tr("使用当前位置（另有 \(candidates.count) 个候选）")).font(.subheadline.weight(.semibold).monospacedDigit())
                    Text(tr("让圆圈贴合杠铃片外沿，不准可以拖动")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                iconButton(tr("上一个候选"), "chevron.left") { choose((index ?? 0) - 1) }
                iconButton(tr("下一个候选"), "chevron.right") { choose(index.map { $0 + 1 } ?? 0) }
            }
        }
    }

    private var plateRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("杠铃片直径")).font(.subheadline)
                    Text(tr("用来换算实际距离")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                UnitDecimalField(title: tr("杠铃片直径，毫米"), unit: "mm", value: $calibration.plateMM, fraction: 0).frame(width: 120)
            }
            Text(isPlateValid ? tr("标准 20 kg 片和彩色胶片都是 450 mm，小片请量一下外径。") : tr("请填 100 到 1000 mm 之间的数值。"))
                .font(.caption)
                .foregroundStyle(isPlateValid ? Color.secondary : Color.red)
        }
    }

    private func timeSlider(_ title: String, value: Binding<Double>, returnsToStart: Bool) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.subheadline)
            Slider(value: Binding { value.wrappedValue } set: {
                value.wrappedValue = $0
                shownTime = value.wrappedValue
            }, in: 0...max(0.1, info.duration)) { Text(title) } onEditingChanged: { editing in
                if !editing, returnsToStart { shownTime = calibration.start }
            }
            .accessibilityValue(LiftFormat.clock(value.wrappedValue))
            Text(LiftFormat.clock(value.wrappedValue)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
        .frame(minHeight: 44)
    }

    private func nudge(_ title: String, _ icon: String, _ dx: Double, _ dy: Double) -> some View {
        iconButton(title, icon) {
            adjust { c in
                c.x += dx * 0.002
                c.y += dy * 0.002 * info.aspect
            }
        }
        .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 10))
        .buttonRepeatBehavior(.enabled)
    }

    /// 44pt 要写在按钮里面，整块才都能点
    private func iconButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(.rect)
        }
    }

    private func choose(_ i: Int) {
        guard !candidates.isEmpty else { return }
        let n = (i % candidates.count + candidates.count) % candidates.count
        index = n
        calibration.x = candidates[n].x
        calibration.y = candidates[n].y
        calibration.radius = min(max(candidates[n].radius, Self.radiusRange.lowerBound), Self.radiusRange.upperBound)
    }

    private func distance(_ i: Int) -> Double {
        hypot(candidates[i].x - calibration.x, (candidates[i].y - calibration.y) / info.aspect)
    }

    // MARK: 读取

    private func loadFrame() async {
        // 拖动时间滑块时只取停下来的那一帧
        if frame != nil { try? await Task.sleep(for: .milliseconds(60)) }
        guard !Task.isCancelled else { return }
        do {
            let image = try await info.image(at: shownTime, maxSide: 1280)
            guard !Task.isCancelled else { return }
            frame = image
            frameFailed = false
        } catch {
            guard !Task.isCancelled else { return }
            frame = nil
            frameFailed = true
        }
    }

    private func detect() async {
        // 等时间滑块停稳
        if frame != nil { try? await Task.sleep(for: .milliseconds(400)) }
        guard !Task.isCancelled else { return }
        isDetecting = true
        let info = info, start = calibration.start
        let work = Task.detached(priority: .userInitiated) { () -> [LiftCircleFinder.Circle] in
            let image = try await info.image(at: start, maxSide: 1280)
            return try LiftCircleFinder.candidates(in: image)
        }
        let found = await withTaskCancellationHandler { try? await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled else { return }
        isDetecting = false
        candidates = found ?? []
        index = nil
        guard !isManual else { return }
        if isResuming {
            // 丢失的瞬间杠铃片还在附近，太远的候选不会是它
            index = candidates.indices.min { distance($0) < distance($1) }.flatMap { distance($0) < calibration.radius * 3 ? $0 : nil }
            if let index { choose(index) }
        } else { choose(0) }
    }
}
