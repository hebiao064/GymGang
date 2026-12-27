import Foundation

/// 内置动作的讲解。正文在 ExerciseGuideText+*.swift，每个内置动作一行。
struct ExerciseGuide {
    let steps: [String]
    let mistakes: [String]

    static func guide(for seedKey: String) -> ExerciseGuide? { all[seedKey] }

    static let all: [String: ExerciseGuide] = {
        var result: [String: ExerciseGuide] = [:]
        for (key, guide) in parse([chestText, backText, legsText, shouldersText, armsText, glutesText, coreText, fullBodyText].joined(separator: "\n")) {
            assert(result[key] == nil, tr("讲解重复：\(key)"))
            result[key] = guide
        }
        return result
    }()

    /// 格式：key|步骤;步骤;步骤|错误;错误
    static func parse(_ text: String) -> [(key: String, guide: ExerciseGuide)] {
        text.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count == 3 else {
                assertionFailure("讲解格式错误：\(line)")
                return nil
            }
            return (fields[0], ExerciseGuide(steps: sentences(fields[1]), mistakes: sentences(fields[2])))
        }
    }

    private static func sentences(_ text: String) -> [String] {
        text.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
