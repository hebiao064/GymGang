import SwiftData
import SwiftUI

/// 恢复前的内容摘要，确认后合并或替换
struct RestoreView: View {
    private enum Phase { case preview, working(String), done([String]), failed(String) }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let file: BackupFile
    let name: String
    @State private var phase = Phase.preview
    @State private var confirmsReplace = false
    @State private var localWorkouts = 0
    @State private var hasActiveWorkout = false

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .preview: preview
                case .working(let text): VStack(spacing: 16) {
                    ProgressView().controlSize(.large)
                    Text(text).font(.headline)
                    Text(tr("记录很多时需要一两分钟，请保持 App 打开。")).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding()
                case .done(let lines): JobResultView(title: tr("恢复完成"), lines: lines)
                case .failed(let text): JobResultView(title: tr("没有恢复"), lines: [text], isFailed: true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .pageBackground()
            .navigationTitle(tr("恢复数据"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .interactiveDismissDisabled(isWorking)
        .onAppear {
            localWorkouts = (try? context.fetchCount(FetchDescriptor<Workout>())) ?? 0
            hasActiveWorkout = context.activeWorkout != nil
        }
    }

    private var isWorking: Bool { if case .working = phase { true } else { false } }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if case .preview = phase {
            ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
        } else if !isWorking {
            ToolbarItem(placement: .confirmationAction) { Button(tr("完成")) { dismiss() } }
        }
    }

    private var preview: some View {
        PageForm {
            Section {
                LabeledContent(tr("备份时间"), value: BackupText.time(file.createdAt))
                if let span = file.workoutSpan { LabeledContent(tr("训练日期"), value: BackupText.span(span.first, span.last)) }
                LabeledContent(tr("照片"), value: file.includesImages ? tr("已包含") : tr("不包含"))
            } footer: { Text(name) }

            Section(tr("内容")) {
                if file.summary.isEmpty { Text(tr("这份备份里没有任何记录")).foregroundStyle(.secondary) }
                ForEach(file.summary) { LabeledContent($0.title, value: "\($0.count)") }
            }

            Section {
                Button(tr("合并到现有数据")) { start(.merge) }.disabled(file.summary.isEmpty)
            } footer: {
                Text(tr("只补上本机没有的记录，已有的保持不变，不会删除任何内容。"))
            }
            Section {
                Button(tr("替换全部数据"), role: .destructive) { confirmsReplace = true }.disabled(hasActiveWorkout)
            } footer: {
                Text(hasActiveWorkout ? tr("正在训练时不能替换，请先完成或放弃这次训练。") : tr("清空本机现有的记录，再恢复成备份里的样子。替换前会自动保存一份当前数据。") + syncNote + mergeDetails)
            }
        }
        .confirmationDialog(tr("替换全部数据？"), isPresented: $confirmsReplace, titleVisibility: .visible) {
            Button(tr("清空并替换"), role: .destructive) { start(.replace) }
        } message: {
            Text(tr("本机现有的 \(localWorkouts) 次训练和其他记录会被清空，换成 \(BackupText.day(file.createdAt)) 的备份（\(file.workouts.count) 次训练）。") + (file.includesImages ? "" : tr("备份里没有照片，现有的进度照片会保留。")) + syncNote)
        }
    }

    private var syncNote: String {
        if AccountStore.shared.profile != nil { return tr("你已登录账号，替换后云端和其他设备上的记录也会跟着变成备份里的样子；只想改这台手机的话，请先退出登录。") }
        return AccountStore.shared.isSignedOut ? tr("你没有登录，现在只改这台手机，重新登录后会和云端合并。") : ""
    }

    /// 只放在按钮下面，确认框里放不下
    private var mergeDetails: String { AccountStore.shared.isSignedOut ? tr("两边不一样的以云端为准；云端已删、备份里还有的会回到所有设备。没上传过的记录只留在自动备份里。") : "" }

    private func start(_ mode: BackupService.Mode) {
        phase = .working(mode == .merge ? tr("正在合并") : tr("正在替换"))
        Task {
            do {
                let result = try await BackupActions.restore(file, mode: mode, in: context)
                var lines = [result.added.isEmpty ? tr("没有需要新增的记录") : tr("已恢复 ") + result.added.map { "\($0.title) \($0.count)" }.joined(separator: tr("、"))]
                if mode == .merge, result.skipped > 0 { lines.append(tr("跳过本机已有的 \(result.skipped) 条")) }
                if mode == .replace { lines.append(tr("替换前的数据保存在「数据备份」页的自动备份里")) }
                phase = .done(lines)
            } catch {
                phase = .failed(tr("\(error.localizedDescription)\n现有数据没有变化。"))
            }
        }
    }
}
