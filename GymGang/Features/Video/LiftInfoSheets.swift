import AVFoundation
import SwiftData
import SwiftUI

/// 刚选好、还没保存的视频
struct LiftVideoDraft: Identifiable {
    let id = UUID()
    let url: URL
    let preview: UIImage
    let duration: Double
    let date: Date

    static func load(_ url: URL) async throws -> LiftVideoDraft {
        let info = try await LiftVideoInfo.load(url)
        let frame = try await info.image(at: 0, maxSide: 600)
        let shot = try? await info.asset.load(.creationDate)?.load(.dateValue)
        return LiftVideoDraft(url: url, preview: UIImage(cgImage: frame), duration: info.duration, date: min(shot ?? Date(), Date()))
    }
}

/// 新建：填写动作和重量
struct LiftNewVideoSheet: View {
    let draft: LiftVideoDraft
    let onCreate: (LiftVideo) -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var weightKg = 0.0
    @State private var date: Date
    @State private var failed = false
    @State private var isSaved = false

    init(draft: LiftVideoDraft, onCreate: @escaping (LiftVideo) -> Void) {
        self.draft = draft
        self.onCreate = onCreate
        _date = State(initialValue: draft.date)
    }

    var body: some View {
        NavigationStack {
            PageForm {
                Section {
                    Image(uiImage: draft.preview)
                        .resizable()
                        .scaledToFit()
                        .clipShape(.rect(cornerRadius: 12))
                        .frame(height: 220)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(tr("视频首帧，时长 \(LiftFormat.clock(draft.duration))"))
                }
                .listRowBackground(Color.clear)
                LiftInfoFields(name: $name, weightKg: $weightKg, date: $date)
                Section(tr("拍摄建议")) {
                    Label(tr("手机固定在身体侧面，与杠铃片差不多高"), systemImage: "iphone.gen3")
                    Label(tr("整组都要看到完整的杠铃片，不要被人或架子挡住"), systemImage: "eye")
                    Label(tr("用普通速度拍摄；做过慢动作效果的视频，算出的速度会偏低"), systemImage: "speedometer")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .navigationTitle(tr("新建分析"))
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("下一步"), action: save) }
                LiftKeyboardDone()
            }
            .alert(tr("保存失败"), isPresented: $failed) { Button(tr("好")) {} } message: { Text(tr("请检查设备剩余空间后重试。")) }
        }
        .onDisappear { if !isSaved { LiftFiles.remove(draft.url) } }
    }

    private func save() {
        do {
            let video = try LiftVideoService.create(from: draft.url, name: name, weightKg: weightKg, date: date, in: context)
            isSaved = true
            onCreate(video)
            dismiss()
        } catch { failed = true }
    }
}

/// 修改已有记录的动作、重量、日期
struct LiftEditInfoSheet: View {
    let video: LiftVideo
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var weightKg: Double
    @State private var date: Date

    init(video: LiftVideo) {
        self.video = video
        _name = State(initialValue: video.displayName)
        _weightKg = State(initialValue: video.weightKg)
        _date = State(initialValue: video.date)
    }

    var body: some View {
        NavigationStack {
            PageForm { LiftInfoFields(name: $name, weightKg: $weightKg, date: $date) }
                .navigationTitle(tr("修改信息"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(tr("保存")) {
                            video.exerciseName = LiftVideoService.cleaned(name, original: video.exerciseName)
                            video.weightKg = weightKg
                            video.date = date
                            try? context.save()
                            dismiss()
                        }
                    }
                    LiftKeyboardDone()
                }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct LiftInfoFields: View {
    @Binding var name: String
    @Binding var weightKg: Double
    @Binding var date: Date
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @State private var browsing = false

    var body: some View {
        Section {
            TextField(tr("动作名称，例如 深蹲"), text: $name).submitLabel(.done)
            Button(tr("从动作库选"), systemImage: "books.vertical") { browsing = true }
                .sheet(isPresented: $browsing) {
                    NavigationStack {
                        ExerciseListView { name = $0.displayName }   // 选好后它会自己关闭
                    }
                }
            LabeledContent(tr("重量（\(unit.label)）")) { WeightField(kg: $weightKg).frame(width: 110) }
            DatePicker(tr("日期"), selection: $date, in: ...Date(), displayedComponents: .date)
        }
    }
}

/// 重量用数字键盘，没有回车键
private struct LiftKeyboardDone: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button(tr("完成")) { TrainingKeyboard.hide() }
        }
    }
}
