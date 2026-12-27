import SwiftData
import SwiftUI

/// 两张进度照片对比：并排或滑动
struct ProgressPhotoCompareView: View {
    @Environment(\.modelContext) private var context
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Query(sort: \ProgressPhoto.date) private var photos: [ProgressPhoto]
    @State private var pose = ProgressPhotoPose.front
    @State private var slides = false
    @State private var leftID: UUID?
    @State private var rightID: UUID?
    @State private var divider: CGFloat = 0.5
    /// 两侧日期附近的体重
    @State private var weights: [UUID: Double] = [:]

    private var candidates: [ProgressPhoto] { photos.filter { $0.pose == pose.rawValue } }

    var body: some View {
        let list = candidates
        let left = list.first { $0.id == leftID }, right = list.first { $0.id == rightID }
        ScrollView {
            VStack(spacing: 16) {
                Picker(tr("姿势"), selection: $pose) {
                    ForEach(ProgressPhotoPose.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                if let left, let right {
                    Picker(tr("对比方式"), selection: $slides) {
                        Text(tr("并排")).tag(false)
                        Text(tr("滑动")).tag(true)
                    }
                    .pickerStyle(.segmented)

                    if slides { sliding(left, right) } else { sideBySide(left, right) }

                    HStack(alignment: .top, spacing: 12) {
                        dateMenu(left, list, tr("左侧照片")) { leftID = $0 }
                        dateMenu(right, list, tr("右侧照片")) { rightID = $0 }
                    }
                    summary(left, right)
                } else {
                    ContentUnavailableView(tr("\(pose.title)照片不足两张"), systemImage: "rectangle.split.2x1",
                                           description: Text(tr("同一姿势有两张以上照片时才能对比")))
                        .padding(.top, 60)
                }
            }
            .padding()
        }
        .pageBackground()
        .navigationTitle(tr("照片对比"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard leftID == nil else { return }
            // 默认打开第一个能对比的姿势
            if let p = ProgressPhotoPose.allCases.first(where: { p in photos.filter { $0.pose == p.rawValue }.count > 1 }) { pose = p }
            reset()
        }
        .onChange(of: pose) { reset() }
        .onChange(of: [leftID, rightID]) { loadWeights() }
    }

    /// 默认对比最早和最近
    private func reset() {
        let list = candidates
        leftID = list.count > 1 ? list.first?.id : nil
        rightID = list.count > 1 ? list.last?.id : nil
        divider = 0.5
    }

    private func image(_ photo: ProgressPhoto) -> some View {
        ProgressPhotoImageView(photo: photo, maxPixel: 1200).id(photo.id)
    }

    private func sideBySide(_ left: ProgressPhoto, _ right: ProgressPhoto) -> some View {
        HStack(spacing: 4) {
            // 两侧可能选了同一张，不能用照片 id 当标识
            ForEach(Array([left, right].enumerated()), id: \.offset) { _, p in
                image(p)
                    .aspectRatio(3 / 5, contentMode: .fit)
                    .background(Color(.tertiarySystemFill))
                    .clipShape(.rect(cornerRadius: 12))
                    .accessibilityElement()
                    .accessibilityLabel(tr("\(BodyDate.full(p.date))的\(pose.title)照片"))
                    .accessibilityAddTraits(.isImage)
            }
        }
    }

    private func sliding(_ left: ProgressPhoto, _ right: ProgressPhoto) -> some View {
        GeometryReader { geo in
            let x = geo.size.width * divider
            ZStack(alignment: .leading) {
                image(right)
                image(left).mask(alignment: .leading) { Rectangle().frame(width: x) }
                Rectangle().fill(.white).frame(width: 2).shadow(radius: 2).offset(x: x - 1)
                Image(systemName: "arrow.left.and.right")
                    .font(.footnote.bold()).foregroundStyle(.black)
                    .frame(width: 44, height: 44)
                    .background(.white, in: .circle)
                    .shadow(radius: 3)
                    .offset(x: x - 22)
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 4).onChanged { divider = min(max($0.location.x / max(geo.size.width, 1), 0), 1) })
        }
        .aspectRatio(3 / 4, contentMode: .fit)
        .background(Color(.tertiarySystemFill))
        .clipShape(.rect(cornerRadius: 12))
        .accessibilityElement()
        .accessibilityLabel(tr("滑动对比，左侧 \(BodyDate.full(left.date))，右侧 \(BodyDate.full(right.date))"))
        .accessibilityValue(tr("分界线在 \(Int(divider * 100))%"))
        .accessibilityAdjustableAction { divider = min(max(divider + ($0 == .increment ? 0.1 : -0.1), 0), 1) }
    }

    private func dateMenu(_ selected: ProgressPhoto, _ list: [ProgressPhoto], _ label: String, choose: @escaping (UUID) -> Void) -> some View {
        Menu {
            ForEach(list.reversed()) { p in
                Button { choose(p.id) } label: {
                    let text = title(p, in: list)
                    if p.id == selected.id { Label(text, systemImage: "checkmark") } else { Text(text) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(BodyDate.full(selected.date)).monospacedDigit()
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .font(.subheadline.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 10))
        }
        .accessibilityLabel(tr("\(label)，\(BodyDate.full(selected.date))"))
    }

    /// 同一天有多张时加序号
    private func title(_ photo: ProgressPhoto, in list: [ProgressPhoto]) -> String {
        let same = list.filter { Calendar.training.isDate($0.date, inSameDayAs: photo.date) }
        guard same.count > 1, let i = same.firstIndex(where: { $0.id == photo.id }) else { return BodyDate.full(photo.date) }
        return tr("\(BodyDate.full(photo.date))（\(i + 1)）")
    }

    private func summary(_ left: ProgressPhoto, _ right: ProgressPhoto) -> some View {
        HStack {
            StatTile(value: tr("\(abs(BodyDate.days(from: left.date, to: right.date))) 天"), label: tr("相隔"))
            if let a = weights[left.id], let b = weights[right.id] {
                StatTile(value: "\(unit.number(a)) → \(unit.number(b))", label: tr("体重（\(unit.label)）"))
            }
        }
        .card()
    }

    private func loadWeights() {
        weights = [:]
        for p in photos where p.id == leftID || p.id == rightID { weights[p.id] = weight(near: p.date) }
    }

    /// 前后 7 天内最接近的一次体重
    private func weight(near date: Date) -> Double? {
        let raw = BodyMetricKind.weight.rawValue
        let from = date.addingTimeInterval(-7 * 86400), to = date.addingTimeInterval(7 * 86400)
        let list = (try? context.fetch(FetchDescriptor<BodyMetric>(predicate: #Predicate { $0.kindRaw == raw && $0.date >= from && $0.date <= to }))) ?? []
        return list.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }?.value
    }
}
