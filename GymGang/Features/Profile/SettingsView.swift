import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @State private var language = AppLanguage.current
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage(Pref.gender) private var gender = Gender.male
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.dark
    @AppStorage(Pref.autoRest) private var autoRest = true
    @AppStorage(Pref.defaultRest) private var defaultRest = 0
    @AppStorage(Pref.restCountUp) private var restCountUp = false
    @AppStorage(Pref.countUpAlert) private var countUpAlert = 0
    @AppStorage(Pref.cycleEnabled) private var cycleEnabled = false
    @AppStorage(Pref.coachEnabled) private var coachEnabled = false
    @AppStorage(Pref.dietEnabled) private var dietEnabled = false
    @AppStorage(CoachPref.lowLessons) private var lowLessons = CoachPref.defaultLowLessons

    var body: some View {
        PageForm {
            Section {
                // 两种语言的标题都写上，选错了也找得回来
                Picker(AppLanguage.current == .zh ? "语言 Language" : "Language 语言", selection: $language) { ForEach(AppLanguage.allCases) { Text($0.title).tag($0) } }   // l10n: 两种语言并排
                Picker(tr("重量单位"), selection: $unit) { ForEach(WeightUnit.allCases) { Text($0.title).tag($0) } }
                Picker(tr("性别"), selection: $gender) { ForEach(Gender.allCases) { Text($0.title).tag($0) } }
                Picker(tr("外观"), selection: $appearance) { ForEach(AppAppearance.allCases) { Text($0.title).tag($0) } }
            } header: {
                Text(tr("通用"))
            } footer: {
                Text(tr("切换单位只改变显示，不会改动已有记录。性别用于力量水平、热量估算和围度项目。"))
            }

            Section {
                Toggle(tr("完成一组后自动休息"), isOn: $autoRest)
                Picker(tr("默认组间休息"), selection: $defaultRest) {
                    Text(tr("按动作推荐")).tag(0)
                    ForEach(Self.options(Self.restOptions, including: defaultRest), id: \.self) { Text(spokenDuration($0).trimmingCharacters(in: .whitespaces)).tag($0) }
                }
                // 手表上加动作时也用它
                .onChange(of: defaultRest) { AppEvents.refresh(in: context) }
                Picker(tr("休息计时方式"), selection: $restCountUp) {
                    Text(tr("倒计时")).tag(false)
                    Text(tr("正计时")).tag(true)
                }
                if restCountUp {
                    Picker(tr("正计时提醒"), selection: $countUpAlert) {
                        Text(tr("不提醒")).tag(0)
                        ForEach(Self.options(Self.restOptions, including: countUpAlert), id: \.self) { Text(spokenDuration($0).trimmingCharacters(in: .whitespaces)).tag($0) }
                    }
                }
            } header: {
                Text(tr("训练"))
            } footer: {
                Text(tr("默认休息时间用于新加入训练的动作，也可以给每个动作单独设置。"))
            }

            Section {
                Toggle(tr("经期记录", "feature"), isOn: $cycleEnabled)
                Toggle(tr("饮食记录"), isOn: $dietEnabled)
                Toggle(tr("教练模式"), isOn: $coachEnabled)
                if coachEnabled {
                    Stepper(value: $lowLessons, in: 0...20) { LabeledContent(tr("课时不足提醒"), value: tr("剩 \(lowLessons) 节")) }
                }
            } header: {
                Text(tr("可选功能"))
            } footer: {
                Text(tr("开启后显示在「我的」页面。教练模式用来管理学员、购课和扣课。关闭只隐藏入口，记录不会删除。"))
            }

            Section {
                NavigationLink(tr("隐藏的动作")) { HiddenExercisesView() }
                NavigationLink(tr("关于")) { AboutView() }
            }
        }
        .navigationTitle(tr("设置"))
        .navigationBarTitleDisplayMode(.inline)
        // 小组件和手表也跟着换
        .onChange(of: language) {
            AppLanguage.set(language)
            AppEvents.refresh(in: context)
        }
        // 小组件也按这个单位显示
        .onChange(of: unit) { old, new in UnitSwitch.changed(from: old, to: new, in: context) }
    }

    private static let restOptions = [30, 45, 60, 75, 90, 120, 150, 180, 240, 300]

    /// 当前值不在预设里时也要能显示出来
    private static func options(_ presets: [Int], including current: Int) -> [Int] {
        current > 0 && !presets.contains(current) ? (presets + [current]).sorted() : presets
    }
}
