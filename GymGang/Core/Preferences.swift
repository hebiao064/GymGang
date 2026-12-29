import Foundation

/// UserDefaults / @AppStorage 的键，统一在这里登记，避免各模块写错。
enum Pref {
    static let unit = "unit"                       // WeightUnit
    static let autoRest = "autoRest"               // Bool，默认 true
    static let defaultRest = "defaultRest"         // Int 秒，所有动作统一用；没设过或 0 表示按动作推荐，见 RestAdvice
    static let gender = "gender"                   // Gender
    static let heightCm = "heightCm"               // Double，默认 0（未填）
    static let birthYear = "birthYear"             // Int，默认 0
    static let nickname = "nickname"               // String
    static let voiceCues = "voiceCues"             // Bool，训练语音播报
    static let voiceLanguage = "voiceLanguage"     // SpeechLanguage，语音记组说哪种语言，默认跟随界面
    // 选哪家、哪个型号只管这台手机：key 不随备份走，设置也不带
    static let voiceProvider = "voiceProvider"     // VoiceProvider，谁来理解说的话，默认 Apple 本机
    static let voiceModel = "voiceModel."          // 后面接 VoiceProvider，String 型号
    static let voiceConsent = "voiceConsent."      // 后面接 VoiceProvider，Bool，同意把话发给这家公司
    static let voiceHomeConsent = "voiceHomeConsent."   // 后面接 VoiceProvider，Bool，没在训练时说的话和模板名也发；没问过就没有值
    static let voiceProblem = "voiceProblem"       // String，上次没连上的原因，连上后清空
    static let voiceFailure = "voiceFailure"       // Data，CloudFailure，最近一次没问成的细节，连上后也留着
    static let restCountUp = "restCountUp"         // Bool，休息用正计时
    static let countUpAlert = "countUpAlert"       // Int 秒，正计时提醒；0 关闭
    static let healthSync = "healthSync"           // Bool，与 Apple 健康同步
    static let appearance = "appearance"           // system / light / dark
    // 字体和字体大小在 TypeSettings 里，只管这台手机，不进备份
    // 0.9.0 去掉的经期、饮食和教练功能，只为了备份和同步不丢旧数据
    static let retired: Set<String> = ["cycleEnabled", "coachEnabled", "coachLowLessons", "kcalGoal", "proteinGoal", "carbsGoal", "fatGoal", "waterGoalMl", "fastingHours"]
}
