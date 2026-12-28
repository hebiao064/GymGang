import Foundation

/// UserDefaults / @AppStorage 的键，统一在这里登记，避免各模块写错。
enum Pref {
    static let unit = "unit"                       // WeightUnit
    static let autoRest = "autoRest"               // Bool，默认 true
    static let defaultRest = "defaultRest"         // Int 秒，默认 90
    static let gender = "gender"                   // Gender
    static let heightCm = "heightCm"               // Double，默认 0（未填）
    static let birthYear = "birthYear"             // Int，默认 0
    static let nickname = "nickname"               // String
    static let voiceCues = "voiceCues"             // Bool，训练语音播报
    static let voiceLanguage = "voiceLanguage"     // SpeechLanguage，语音记组说哪种语言，默认跟随界面
    static let restCountUp = "restCountUp"         // Bool，休息用正计时
    static let countUpAlert = "countUpAlert"       // Int 秒，正计时提醒；0 关闭
    static let healthSync = "healthSync"           // Bool，与 Apple 健康同步
    static let cycleEnabled = "cycleEnabled"       // Bool，经期功能
    static let coachEnabled = "coachEnabled"       // Bool，教练模式
    static let dietEnabled = "dietEnabled"         // Bool，在「我的」里显示饮食
    static let appearance = "appearance"           // system / light / dark
    static let coachLowLessons = "coachLowLessons" // Int，默认 3
    static let kcalGoal = "kcalGoal"               // Double，0 表示未设置
    static let proteinGoal = "proteinGoal"
    static let carbsGoal = "carbsGoal"
    static let fatGoal = "fatGoal"
    static let waterGoalMl = "waterGoalMl"         // Double，默认 2000
}
