#if DEBUG
import Foundation
import SwiftData

extension DemoData {
    /// 三个示例学员：课时充足、即将用完、已归档
    static func fillCoach(_ context: ModelContext) throws {
        if isEnabled { UserDefaults.standard.register(defaults: [Pref.coachEnabled: true]) }
        let samples: [(name: String, phone: String, goal: String, bought: [Int], used: Int, archived: Bool)] = [
            ("陈思远", "138 0000 1234", "增肌", [20, 20], 26, false),
            ("林小雨", "139 0000 5678", "减脂，改善体态", [12], 10, false),
            ("周航", "", "备赛", [10], 10, true),
        ]
        let contents = ["深蹲 60 kg × 8，硬拉 80 kg × 5，腿举 3 组", "卧推 50 kg × 8，上斜哑铃卧推，绳索下压", "引体向上 4 组，坐姿划船，面拉"]
        for (n, s) in samples.enumerated() {
            let client = Client(name: s.name)
            (client.phone, client.goal, client.isArchived) = (s.phone, s.goal, s.archived)
            client.createdAt = Date().addingTimeInterval(Double(n - 120) * 86400)
            context.insert(client)
            for (i, lessons) in s.bought.enumerated() {
                let package = ClientPackage(date: Date().addingTimeInterval(Double(i * 55 - 118) * 86400), lessons: lessons, price: Double(lessons) * 280)
                context.insert(package)
                package.client = client
            }
            for i in 0..<s.used {
                let lesson = ClientLesson(date: Date().addingTimeInterval(-Double(i) * 3.4 * 86400 - 7200 - (s.archived ? 40 * 86400 : 0)), content: contents[i % 3])
                (lesson.setCount, lesson.volumeKg) = (14 + i % 5, 3600 + Double(i % 7) * 260)
                context.insert(lesson)
                lesson.client = client
            }
        }
        try context.save()
    }
}
#endif
