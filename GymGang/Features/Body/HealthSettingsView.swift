import HealthKit
import Observation
import SwiftData
import SwiftUI

/// 正在进行的导入或补写。放在页面之外，离开页面后仍会继续，回来能看到进度。
@MainActor @Observable
final class HealthJob {
    static let shared = HealthJob()
    private(set) var title = ""
    private(set) var done = 0
    private(set) var total = 0
    private(set) var isRunning = false
    private(set) var message = ""
    @ObservationIgnored private var task: Task<Void, Never>?

    /// work 返回结果说明
    func run(_ title: String, _ work: @escaping @MainActor (HealthJob) async throws -> String) {
        guard !isRunning else { return }
        self.title = title
        (done, total, message, isRunning) = (0, 0, "", true)
        task = Task {
            do { message = try await work(self) } catch { message = tr("没有完成：\(error.localizedDescription)") }
            isRunning = false
        }
    }
    func report(_ done: Int, _ total: Int) { (self.done, self.total) = (done, total) }
    func cancel() { task?.cancel() }
}

/// Apple 健康设置
struct HealthSettingsView: View {
    @AppStorage(Pref.healthSync) private var sync = false
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var access: [HealthService.Area: HealthService.Access] = [:]
    @State private var importDays = 90
    @State private var found: [HKWorkout] = []
    @State private var confirmsImport = false
    @State private var backfill: HealthService.Backfill?
    @State private var errorText: String?

    private var job: HealthJob { .shared }
    private let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? tr("本 App")
    private var needsGuide: Bool { sync && access.values.contains { $0 == .denied || $0 == .partial } }

    var body: some View {
        Group {
            if HealthService.isAvailable { form } else {
                ContentUnavailableView(tr("此设备不支持 Apple 健康"), systemImage: "heart.slash", description: Text(tr("训练、饮食和身体数据仍会正常保存在 App 里。")))
            }
        }
        .navigationTitle(tr("Apple 健康"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var form: some View {
        PageForm {
            Section {
                Toggle(tr("同步到 Apple 健康"), isOn: Binding { sync } set: { $0 ? enable() : (sync = false) })
            } footer: {
                Text(tr("开启后，新的训练、饮食、饮水和身体数据会写入「健康」，修改或删除时一并更新；训练结束后读取这段时间的平均心率。关闭后，已写入的数据会保留在「健康」里。"))
            }

            if job.isRunning || !job.message.isEmpty { jobSection }

            if sync {
                Section(tr("写入权限")) {
                    ForEach(HealthService.Area.allCases) { area in
                        LabeledContent(area.title) { accessLabel(access[area] ?? .notAsked) }
                            .accessibilityElement(children: .combine)
                    }
                    if access.values.contains(.notAsked) { Button(tr("继续授权"), action: enable) }
                }
            }
            if needsGuide { guide }

            Section {
                Button(tr("导入体重和体脂率")) {
                    job.run(tr("正在导入体重和体脂率")) { _ in
                        let n = try await HealthService.shared.importBodyMetrics(in: context)
                        return n > 0 ? tr("已导入 \(n) 条体重和体脂率记录") : tr("没有新的体重或体脂率记录。\(Self.readHint)")
                    }
                }
                Picker(tr("训练导入范围"), selection: $importDays) {
                    Text(tr("近 90 天")).tag(90)
                    Text(tr("近 1 年")).tag(365)
                    Text(tr("全部")).tag(0)
                }
                Button(tr("导入其他 App 的训练"), action: findWorkouts)
                Button(tr("补全近一年训练的平均心率")) {
                    job.run(tr("正在读取心率")) { _ in
                        let n = try await HealthService.shared.importHeartRates(days: 365, in: context)
                        return n > 0 ? tr("已补全 \(n) 次训练的平均心率") : tr("没有可补全的训练。\(Self.readHint)")
                    }
                }
            } header: {
                Text(tr("从健康导入"))
            } footer: {
                Text(tr("重复的记录会自动跳过，与已有训练时间重叠的也不会导入。导入后在本 App 删除的记录，再次导入时会重新出现。"))
            }
            .disabled(job.isRunning)

            if sync {
                Section {
                    ForEach(HealthService.Backfill.allCases) { kind in Button(tr("补写\(kind.title)")) { backfill = kind } }
                } header: {
                    Text(tr("补写到健康"))
                } footer: {
                    Text(tr("把开启同步之前的记录写入「健康」，已经写过的不会重复。"))
                }
                .disabled(job.isRunning)
            }

            Section {
                Text(tr("健康数据只在这台设备上的「健康」和本 App 之间读写，不会上传，也不会用于广告。经期记录和进度照片不会写入「健康」。"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .onAppear(perform: refresh)
        .onChange(of: phase) { if phase == .active { refresh() } }
        .confirmationDialog(tr("找到 \(found.count) 次可导入的训练"), isPresented: $confirmsImport, titleVisibility: .visible) {
            Button(tr("导入")) {
                let list = found
                job.run(tr("正在导入训练")) { _ in tr("已导入 \(try HealthService.shared.importWorkouts(list, in: context)) 次训练") }
            }
        } message: { Text(tr("它们会出现在历史和统计的训练次数里，不包含动作和组数。")) }
        .confirmationDialog(tr("补写\(backfill?.title ?? "")？"), isPresented: Binding { backfill != nil } set: { if !$0 { backfill = nil } }, titleVisibility: .visible, presenting: backfill) { kind in
            Button(tr("开始补写")) { start(kind) }
        } message: { _ in Text(tr("记录较多时需要一些时间，可以随时停止。")) }
        .alert(tr("无法连接 Apple 健康"), isPresented: Binding { errorText != nil } set: { if !$0 { errorText = nil } }) {
            Button(tr("好")) {}
        } message: { Text(errorText ?? "") }
    }

    /// 系统不会告诉 App 读取权限是否被拒绝，只能提示用户自己检查
    private static var readHint: String { tr("如果「健康」里有数据，请检查是否允许本 App 读取。") }

    private var jobSection: some View {
        Section {
            if job.isRunning {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(job.title)
                        Spacer()
                        if job.total > 0 { Text("\(job.done)/\(job.total)").monospacedDigit().foregroundStyle(.secondary) } else { ProgressView() }
                    }
                    if job.total > 0 { ProgressView(value: Double(job.done), total: Double(job.total)) }
                }
                .accessibilityElement(children: .combine)
                if job.total > 0 { Button(tr("停止"), role: .destructive) { job.cancel() } }
            } else {
                Text(job.message)
            }
        }
    }

    private var guide: some View {
        Section {
            Text(tr("1. 打开「健康」App，点右上角头像\n2. 在「隐私」里点「App」\n3. 选择「\(appName)」，打开需要的项目"))
                .font(.subheadline)
            Button(tr("打开「健康」App")) { if let url = URL(string: "x-apple-health://") { openURL(url) } }
        } header: {
            Text(tr("有项目没有写入权限"))
        } footer: {
            Text(tr("系统只会弹出一次授权窗口，之后需要手动修改。没有授权的项目会自动跳过，不影响其他功能。"))
        }
    }

    @ViewBuilder
    private func accessLabel(_ a: HealthService.Access) -> some View {
        switch a {
        case .allowed: Label(tr("已允许"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .partial: Label(tr("部分允许"), systemImage: "exclamationmark.circle").foregroundStyle(.orange)
        case .denied: Label(tr("未允许"), systemImage: "xmark.circle").foregroundStyle(.secondary)
        case .notAsked: Text(tr("未授权")).foregroundStyle(.secondary)
        }
    }

    private func refresh() {
        guard HealthService.isAvailable else { return }
        access = Dictionary(uniqueKeysWithValues: HealthService.Area.allCases.map { ($0, HealthService.shared.access($0)) })
    }

    private func enable() {
        Task {
            do {
                try await HealthService.shared.requestSyncAccess()
                sync = true
            } catch {
                errorText = error.localizedDescription
            }
            refresh()
        }
    }

    private func findWorkouts() {
        let days = importDays == 0 ? nil : importDays
        job.run(tr("正在查找训练")) { _ in
            let list = try await HealthService.shared.findWorkouts(days: days, in: context)
            if list.isEmpty { return tr("没有可导入的训练。\(Self.readHint)") }
            found = list
            confirmsImport = true
            return tr("找到 \(list.count) 次可导入的训练")
        }
    }

    private func start(_ kind: HealthService.Backfill) {
        job.run(tr("正在补写\(kind.title)")) { job in
            let r = try await HealthService.shared.backfill(kind, in: context) { job.report($0, $1) }
            if r.written + r.skipped + r.failed == 0 { return tr("没有需要补写的记录") }
            var parts = [tr("已写入 \(r.written) 条")]
            if r.skipped > 0 { parts.append(tr("跳过 \(r.skipped) 条（没有数值、时长不对或没有权限）")) }
            if r.failed > 0 { parts.append(tr("\(r.failed) 条没有写入，请检查权限后重试")) }
            return (Task.isCancelled ? tr("已停止。") : "") + parts.joined(separator: tr("，"))
        }
    }
}
