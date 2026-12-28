import PhotosUI
import SwiftData
import SwiftUI

/// 新建或编辑自定义动作
struct ExerciseEditorView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<Exercise> { !$0.isArchived }) private var all: [Exercise]
    @State private var draft: ExerciseDraft
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var loadingPhoto = false
    @State private var photoFailed = false
    @State private var confirmDiscard = false
    private let original: ExerciseDraft
    /// 为空表示新建
    private let exercise: Exercise?
    private let onSave: (Exercise) -> Void

    init(draft: ExerciseDraft = ExerciseDraft(), onSave: @escaping (Exercise) -> Void = { _ in }) {
        exercise = nil
        original = draft
        _draft = State(initialValue: draft)
        self.onSave = onSave
    }
    init(exercise: Exercise) {
        self.exercise = exercise
        original = ExerciseDraft(exercise)
        _draft = State(initialValue: original)
        onSave = { _ in }
    }

    private var hasSameName: Bool {
        !draft.trimmedName.isEmpty && all.contains { ($0.name == draft.trimmedName || $0.displayName == draft.trimmedName) && $0.id != exercise?.id }
    }
    private var hasHistory: Bool { !(exercise?.entries ?? []).isEmpty }

    var body: some View {
        NavigationStack {
            PageForm {
                Section {
                    TextField(tr("动作名称"), text: $draft.name)
                } footer: {
                    if hasSameName { Text(tr("动作库里已经有同名动作")) }
                }
                Section(tr("目标肌群")) {
                    Picker(tr("主要肌群"), selection: $draft.muscle) { ForEach(Muscle.allCases) { Text($0.title).tag($0) } }
                    if !draft.muscle.subs.isEmpty {
                        Picker(tr("细分"), selection: $draft.subMuscle) {
                            Text(tr("不细分")).tag(SubMuscle?.none)
                            ForEach(draft.muscle.subs) { Text($0.title).tag(SubMuscle?.some($0)) }
                        }
                    }
                    NavigationLink {
                        SecondaryMusclePicker(primary: draft.muscle, selection: $draft.secondary)
                    } label: {
                        LabeledContent(tr("辅助肌群"), value: secondaryText)
                    }
                }
                Section {
                    Picker(tr("器材"), selection: $draft.equipment) { ForEach(Equipment.allCases) { Text($0.title).tag($0) } }
                    Picker(tr("记录方式"), selection: $draft.mode) { ForEach(TrackingMode.allCases) { Text($0.title).tag($0) } }
                    RestPicker(seconds: $draft.defaultRest, advice: draft.restAdvice)
                } footer: {
                    if draft.mode != original.mode && hasHistory { Text(tr("已有的历史记录会按新的记录方式显示，原始数据不变")) }
                }
                photoSection
            }
            .navigationTitle(exercise == nil ? tr("新建动作") : tr("编辑动作"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("取消")) { if draft == original { dismiss() } else { confirmDiscard = true } }
                        .confirmationDialog(tr("放弃刚才的修改？"), isPresented: $confirmDiscard, titleVisibility: .visible) {
                            Button(tr("放弃修改"), role: .destructive) { dismiss() }
                            Button(tr("继续编辑"), role: .cancel) {}
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("保存"), action: save).disabled(draft.trimmedName.isEmpty || loadingPhoto)
                }
            }
            .interactiveDismissDisabled(draft != original)
            .onChange(of: draft.muscle) {
                draft.subMuscle = nil
                draft.secondary.remove(draft.muscle)
            }
            .task(id: pickedPhoto) { await loadPhoto() }
            .alert(tr("无法读取这张图片"), isPresented: $photoFailed) {} message: { Text(tr("请换一张图片再试")) }
        }
    }

    private var secondaryText: String {
        let names = Muscle.allCases.filter { draft.secondary.contains($0) }.map(\.title)
        return names.isEmpty ? tr("无") : names.joined(separator: tr("、"))
    }

    private var photoSection: some View {
        Section {
            if let data = draft.imageData, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 220)
                    .clipShape(.rect(cornerRadius: 12))
                    .accessibilityLabel(tr("动作图片"))
            }
            PhotosPicker(selection: $pickedPhoto, matching: .images) {
                HStack {
                    Label(draft.imageData == nil ? tr("选择图片") : tr("更换图片"), systemImage: "photo")
                    if loadingPhoto {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(loadingPhoto)
            if draft.imageData != nil {
                Button(tr("移除图片"), systemImage: "trash", role: .destructive) {
                    draft.imageData = nil
                    pickedPhoto = nil
                }
            }
        } header: {
            Text(tr("图片"))
        } footer: {
            Text(tr("不设置图片时，会显示目标肌群的示意图"))
        }
    }

    private func loadPhoto() async {
        guard let pickedPhoto else { return loadingPhoto = false }
        loadingPhoto = true
        // 又选了另一张时，由新的任务负责复位
        defer { if !Task.isCancelled { loadingPhoto = false } }
        let raw = try? await pickedPhoto.loadTransferable(type: Data.self)
        guard !Task.isCancelled else { return }
        // 解码大图较慢，放到后台
        let data = await Task.detached { raw.flatMap { ExerciseImage.compressed($0) } }.value
        guard !Task.isCancelled else { return }
        if let data { draft.imageData = data } else { photoFailed = true }
    }

    private func save() {
        let target: Exercise
        if let exercise { target = exercise } else {
            target = Exercise(name: draft.trimmedName, muscle: draft.muscle, equipment: draft.equipment)
            context.insert(target)
        }
        draft.apply(to: target)
        try? context.save()
        onSave(target)
        dismiss()
    }
}

private struct SecondaryMusclePicker: View {
    let primary: Muscle
    @Binding var selection: Set<Muscle>

    var body: some View {
        List(Muscle.allCases.filter { $0 != primary && $0 != .fullBody && $0 != .cardio }) { muscle in
            let on = selection.contains(muscle)
            Button {
                if on { selection.remove(muscle) } else { selection.insert(muscle) }
            } label: {
                HStack {
                    Text(muscle.title).foregroundStyle(Color.primary)
                    Spacer()
                    if on { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor) }
                }
                .contentShape(.rect)
            }
            .accessibilityAddTraits(on ? .isSelected : [])
        }
        .navigationTitle(tr("辅助肌群"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 给一个动作选组间休息；0 表示没单独设过
struct RestPicker: View {
    @Binding var seconds: Int
    let advice: RestAdvice
    @AppStorage(Pref.defaultRest) private var uniform = 0
    static let choices = [15, 30, 45, 60, 75, 90, 120, 150, 180, 210, 240, 300, 360, 420, 480, 600]

    var body: some View {
        let recommended = advice.seconds
        // 设置里没统一设过时，不单独设就是推荐值，所以推荐那一档存 0，不再另列「跟随全局」
        let isDefault = uniform == 0 && recommended != nil
        Picker(tr("组间休息"), selection: isDefault ? Binding { seconds == recommended ? 0 : seconds } set: { seconds = $0 } : $seconds) {
            if !isDefault {
                let rest = uniform > 0 ? uniform : advice.defaultSeconds
                Text(rest > 0 ? tr("跟随全局（\(Self.text(rest))）") : tr("不计时")).tag(0)
            }
            ForEach(RestAdvice.options(Self.choices, including: seconds, recommended), id: \.self) {
                Text(RestAdvice.label(Self.text($0), $0, recommended: recommended)).tag(isDefault && $0 == recommended ? 0 : $0)
            }
        }
    }

    static func text(_ s: Int) -> String {
        if s < 60 { return tr("\(s) 秒") }
        return s % 60 == 0 ? tr("\(s / 60) 分钟") : tr("\(s / 60) 分 \(s % 60) 秒")
    }
}

/// 找回隐藏的内置动作和删除的自定义动作
struct HiddenExercisesView: View {
    @Query(filter: #Predicate<Exercise> { $0.isHidden && !$0.isArchived }, sort: \Exercise.name) private var hidden: [Exercise]
    @Query(filter: #Predicate<Exercise> { $0.isArchived }, sort: \Exercise.name) private var archived: [Exercise]

    var body: some View {
        PageList {
            if !hidden.isEmpty {
                Section(tr("隐藏的动作")) { ForEach(hidden) { exercise in row(exercise) { exercise.isHidden = false } } }
            }
            if !archived.isEmpty {
                Section(tr("已删除的自定义动作")) { ForEach(archived) { exercise in row(exercise) { exercise.isArchived = false } } }
            }
        }
        .overlay {
            if hidden.isEmpty && archived.isEmpty {
                ContentUnavailableView(tr("没有隐藏的动作"), systemImage: "eye", description: Text(tr("在动作详情右上角的菜单里可以隐藏用不到的动作，隐藏后会出现在这里")))
            }
        }
        .navigationTitle(tr("隐藏的动作"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if hidden.count > 1 {
                ToolbarItem(placement: .topBarTrailing) { Button(tr("全部恢复")) { hidden.forEach { $0.isHidden = false } } }
            }
        }
    }

    private func row(_ exercise: Exercise, restore: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            ExerciseThumb(exercise: exercise, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise.displayName).lineLimit(2)
                Text("\(exercise.muscle.title) · \(exercise.equipment.title)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(tr("恢复")) { withAnimation { restore() } }
                .buttonStyle(.bordered)
                .accessibilityLabel(tr("恢复\(exercise.displayName)"))
        }
    }
}
