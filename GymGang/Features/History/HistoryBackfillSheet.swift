import SwiftData
import SwiftUI

/// 补录训练：先填时间，保存后进入编辑页添加动作
struct HistoryBackfillSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let onCreate: (Workout) -> Void
    @State private var name = ""
    @State private var start: Date
    @State private var minutes = 60
    /// 表单关闭动画期间不能再点一次，否则会多出一条空训练
    @State private var isCreated = false

    init(day: Date?, onCreate: @escaping (Workout) -> Void) {
        self.onCreate = onCreate
        let latest = Date().addingTimeInterval(-3600)
        let evening = day.flatMap { Calendar.training.date(bySettingHour: 18, minute: 0, second: 0, of: $0) } ?? latest
        _start = State(initialValue: min(evening, latest))
    }

    /// 结束时间不能晚于现在
    private var latestStart: Date { Date().addingTimeInterval(TimeInterval(-minutes * 60)) }

    var body: some View {
        NavigationStack {
            PageForm {
                Section {
                    TextField(tr("训练名称（可不填）"), text: $name)
                    DatePicker(tr("开始时间"), selection: $start, in: ...latestStart)
                    Stepper(tr("时长 \(HistoryText.hours(TimeInterval(minutes * 60)))"), value: $minutes, in: 5...600, step: 5)
                } footer: {
                    Text(tr("下一步添加动作和组数。没有添加动作的训练不会保留。"))
                }
            }
            .onChange(of: minutes) { start = min(start, latestStart) }
            .navigationTitle(tr("补录训练", "action"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("下一步")) {
                        guard !isCreated else { return }
                        isCreated = true
                        onCreate(HistoryActions.backfill(name: name, start: start, minutes: minutes, in: context))
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
