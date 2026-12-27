import Charts
import SwiftData
import SwiftUI

/// 身体数据首页
struct BodyDataView: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage(Pref.gender) private var gender = Gender.male
    @AppStorage(Pref.heightCm) private var heightCm = 0.0
    @AppStorage(Pref.birthYear) private var birthYear = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var sheet: Sheet?

    private enum Sheet: Int, Identifiable {
        case record, profile
        var id: Int { rawValue }
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                BodyWeightCard(unit: unit)
                LazyVGrid(columns: columns, spacing: 12) {
                    BodyMetricTile(kind: .bodyFat, unit: unit)
                    BodyMetricTile(kind: .muscleMass, unit: unit)
                    BodyBMITile(heightCm: heightCm) { sheet = .profile }
                    BodyRatioTile()
                }
                profileCard

                SectionTitle(tr("围度"))
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(BodyMetricKind.girths(for: gender)) { BodyMetricTile(kind: $0, unit: unit) }
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(tr("左右对比"))
                    VStack(spacing: 0) {
                        ForEach(Array(BodyMetricKind.pairs.enumerated()), id: \.offset) { i, pair in
                            if i > 0 { Divider() }
                            BodyPairRow(title: pair.title, left: pair.left, right: pair.right)
                        }
                    }
                    .card(padding: 12)
                    Text(tr("差值为右侧减左侧，取两侧各自最近一次记录。轻微差异很常见，测量位置和松紧也会带来误差。"))
                        .font(.footnote).foregroundStyle(.secondary)
                }

                ProgressPhotoCard()
            }
            .padding()
        }
        .pageBackground()
        .navigationTitle(tr("身体数据"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(tr("记录"), systemImage: "plus") { sheet = .record }
            }
        }
        .sheet(item: $sheet) {
            switch $0 {
            case .record: BodyQuickEntrySheet()
            case .profile: BodyProfileSheet()
            }
        }
    }

    private var profileCard: some View {
        Button { sheet = .profile } label: {
            HStack(spacing: 12) {
                item(gender.title, tr("性别"))
                item(heightCm > 0 ? "\(BodyMetricKind.format(heightCm)) cm" : tr("未填"), tr("身高"))
                item(BodyMath.age(birthYear: birthYear).map { tr("\($0) 岁") } ?? tr("未填"), tr("年龄"))
                Image(systemName: "pencil").foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .contentShape(.rect)
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(tr("编辑个人信息"))
    }

    private func item(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.body.weight(.medium).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension FetchDescriptor where T == BodyMetric {
    /// 某一项最近的若干条，从新到旧
    static func recent(_ kind: BodyMetricKind, limit: Int) -> FetchDescriptor<BodyMetric> {
        let raw = kind.rawValue
        var d = FetchDescriptor<BodyMetric>(predicate: #Predicate { $0.kindRaw == raw }, sortBy: [SortDescriptor(\.date, order: .reverse)])
        d.fetchLimit = limit
        return d
    }
}

// 每张卡片只查自己需要的几条，历史再多也不用全表扫描。

private struct BodyWeightCard: View {
    let unit: WeightUnit
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(.recent(.weight, limit: 30)) private var recent: [BodyMetric]

    var body: some View {
        NavigationLink { BodyMetricDetailView(kind: .weight) } label: {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(tr("体重")).font(.subheadline).foregroundStyle(.secondary)
                    if let latest = recent.first {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(BodyMetricKind.weight.number(latest.value, unit: unit))
                                .font(.system(.largeTitle, design: .rounded, weight: .bold).monospacedDigit())
                            Text(unit.label).font(.headline).foregroundStyle(.secondary)
                        }
                        .lineLimit(1).minimumScaleFactor(0.6)
                        BodyChangeText(kind: .weight, unit: unit, latest: latest, previous: recent.dropFirst().first)
                    } else {
                        Text(tr("未记录")).font(.title2.bold())
                        Text(tr("点右上角 + 记录第一次")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if recent.count > 2, !typeSize.isAccessibilitySize { sparkline }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .contentShape(.rect)
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(tr("查看趋势和历史"))
    }

    private var sparkline: some View {
        Chart(recent) { m in
            LineMark(x: .value(tr("日期"), m.date), y: .value(tr("体重"), m.value)).lineStyle(.init(lineWidth: 2))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: BodyMath.yDomain(recent.map(\.value)))
        .frame(width: 110, height: 52)
        .accessibilityHidden(true)
    }
}

/// 较上次的变化和记录日期
private struct BodyChangeText: View {
    let kind: BodyMetricKind
    let unit: WeightUnit
    let latest: BodyMetric
    let previous: BodyMetric?
    var body: some View {
        let date = BodyDate.friendly(latest.date)
        Text(previous.map { tr("较上次 \(kind.changeText(latest.value - $0.value, unit: unit)) · \(date)") } ?? tr("首次记录 · \(date)"))
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct BodyMetricTile: View {
    let kind: BodyMetricKind
    let unit: WeightUnit
    @Query private var recent: [BodyMetric]

    init(kind: BodyMetricKind, unit: WeightUnit) {
        self.kind = kind
        self.unit = unit
        _recent = Query(.recent(kind, limit: 2))
    }

    var body: some View {
        NavigationLink { BodyMetricDetailView(kind: kind) } label: {
            BodyTileLabel(title: kind.title, value: recent.first.map { kind.text($0.value, unit: unit) }) {
                if let latest = recent.first {
                    BodyChangeText(kind: kind, unit: unit, latest: latest, previous: recent.dropFirst().first)
                } else {
                    Text(tr("点击添加")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(tr("查看趋势和历史"))
    }
}

private struct BodyTileLabel<Footer: View>: View {
    let title: String
    let value: String?
    @ViewBuilder var footer: Footer
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(value ?? "—")
                .font(.title3.bold().monospacedDigit())
                .foregroundStyle(value == nil ? .tertiary : .primary)
                .lineLimit(1).minimumScaleFactor(0.6)
            footer
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .contentShape(.rect)
        .card(padding: 14)
    }
}

private struct BodyBMITile: View {
    let heightCm: Double
    let editProfile: () -> Void
    @Query(.recent(.weight, limit: 1)) private var weight: [BodyMetric]
    @State private var showsInfo = false

    var body: some View {
        let bmi = weight.first.flatMap { BodyMath.bmi(weightKg: $0.value, heightCm: heightCm) }
        Button { if heightCm > 0 { showsInfo = true } else { editProfile() } } label: {
            BodyTileLabel(title: "BMI", value: bmi.map { BodyMetricKind.format($0) }) {
                Text(heightCm <= 0 ? tr("填写身高后计算") : bmi == nil ? tr("记录体重后计算") : tr("按最近体重计算"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .alert(tr("关于 BMI"), isPresented: $showsInfo) {
            Button(tr("知道了")) {}
        } message: {
            Text(tr("BMI = 体重(kg) ÷ 身高(m)²。国内成人常用参考范围是 18.5–23.9。它不区分肌肉和脂肪，肌肉量较多的人数值会偏高，建议结合体脂和围度一起看。"))
        }
    }
}

private struct BodyRatioTile: View {
    @Query(.recent(.waist, limit: 1)) private var waist: [BodyMetric]
    @Query(.recent(.hip, limit: 1)) private var hip: [BodyMetric]
    var body: some View {
        let ratio = waist.first.flatMap { w in hip.first.flatMap { $0.value > 0 ? w.value / $0.value : nil } }
        BodyTileLabel(title: tr("腰臀比"), value: ratio.map { BodyMetricKind.format($0, fraction: 2) }) {
            Text(ratio == nil ? tr("记录腰围和臀围后计算") : tr("腰围 ÷ 臀围")).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct BodyPairRow: View {
    let title: String
    let left: BodyMetricKind
    let right: BodyMetricKind
    @Query private var leftRecent: [BodyMetric]
    @Query private var rightRecent: [BodyMetric]

    init(title: String, left: BodyMetricKind, right: BodyMetricKind) {
        self.title = title
        self.left = left
        self.right = right
        _leftRecent = Query(.recent(left, limit: 1))
        _rightRecent = Query(.recent(right, limit: 1))
    }

    var body: some View {
        HStack(spacing: 8) {
            side(tr("左"), left, leftRecent.first)
            VStack(spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                if let l = leftRecent.first, let r = rightRecent.first {
                    Text(difference(r.value - l.value)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            side(tr("右"), right, rightRecent.first)
        }
        .frame(minHeight: 60)
    }

    private func difference(_ d: Double) -> String {
        let text = BodyMetricKind.leftArm.changeText(d, unit: .kg)
        return text == tr("持平") ? tr("相同") : tr("差 \(text)")
    }

    private func side(_ label: String, _ kind: BodyMetricKind, _ metric: BodyMetric?) -> some View {
        NavigationLink { BodyMetricDetailView(kind: kind) } label: {
            VStack(spacing: 2) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(metric.map { kind.text($0.value, unit: .kg) } ?? tr("未记录"))
                    .font(.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(metric == nil ? .secondary : .primary)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("\(kind.title)，\(metric.map { kind.text($0.value, unit: .kg) } ?? tr("未记录"))"))
        .accessibilityAddTraits(.isButton)
    }
}
