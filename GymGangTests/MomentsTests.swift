import SwiftData
import XCTest
@testable import GymGang

@MainActor
final class MomentsTests: XCTestCase {
    private func json<T: Decodable>(_ type: T.Type, _ text: String) throws -> T { try JSONDecoder().decode(type, from: Data(text.utf8)) }

    /// 服务器给的字段都读得出来
    func testDecodesPosts() throws {
        let page = try json(AccountAPI.FeedPage.self, """
        {"posts":[{"id":"p1","author":{"id":"a","name":"阿棠","avatar":null,"relation":"friend"},"at":1766800000000,"text":"练完了",
        "card":{"name":"推日","sets":18,"seconds":3000,"volumeKg":8000,"lift":"杠铃卧推","liftKey":"","equipment":"barbell","mode":"weightReps","weightKg":60,"reps":5,"isPounds":false},
        "photos":[{"sha":"s","thumb":"t","w":1200,"h":900}],"scope":"public","people":[],"mentions":[{"id":"b","name":"老周"}],"publishesAt":null,
        "likes":{"count":38,"mine":true,"names":[{"id":"b","name":"老周"}]},
        "comments":[{"id":"c1","author":{"id":"b","name":"老周","avatar":null},"replyTo":{"id":"a","name":"阿棠"},"text":"好","at":1766800000001,"canDelete":false}],"commentCount":1}],"next":1766800000000,"unread":3}
        """)
        let post = try XCTUnwrap(page.posts.first)
        XCTAssertEqual(post.author.relation, .friend)
        XCTAssertEqual(post.likes.names.first?.relation, MomentPerson.Relation.none)
        XCTAssertEqual(post.comments.first?.replyTo?.name, "阿棠")
        XCTAssertEqual([page.next, page.unread], [1766800000000, 3])
        XCTAssertEqual(post.card?.line(.kg), "18 组 · 50 分钟 · 杠铃卧推 60 kg")
        XCTAssertEqual(post.card?.line(.lb), "18 组 · 50 分钟 · 杠铃卧推 135 lb", "看的人用磅，就是一边一片 45")
    }

    func testCardComesFromMainLift() throws {
        let container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, isStoredInMemoryOnly: true)), context = container.mainContext
        try Seed.run(context)
        let workout = Workout(name: "推日", startedAt: Date().addingTimeInterval(-3120))
        context.insert(workout)
        for (key, weights) in [("db_bench", [40.0]), ("bench_press", [20, 60, 70, 65])] {
            let entry = WorkoutService.add(try XCTUnwrap(context.exercisesByKey()[key]), to: workout, sets: weights.count, in: context)
            for (set, weight) in zip(entry.sortedSets, weights) { (set.weightKg, set.reps, set.isCompleted) = (weight, 8, weight != 65) }
            if weights.count > 1 { entry.sortedSets[0].kind = .warmup }
        }
        let card = MomentCard(workout, until: workout.startedAt.addingTimeInterval(3120))
        XCTAssertEqual([card.liftKey, card.equipment, card.mode], ["bench_press", "barbell", "weightReps"])
        XCTAssertEqual([card.weightKg, Double(card.reps), Double(card.seconds)], [70, 8, 3120], "没做完的和热身不算")
    }

    /// 发出去之前一直留着，重开 App 还在；同一条只留最新的
    func testOutboxKeepsLatest() throws {
        let file = "test-outbox-\(UUID().uuidString).json"
        defer { AccountFiles.delete(file) }
        let box = MomentOutbox(file: file)
        var item = MomentOutbox.Item(userID: "nobody", text: "第一版")
        box.add(item)
        item.text = "第二版"
        box.add(item)
        XCTAssertEqual(box.items.map(\.text), ["第二版"])
        XCTAssertEqual(MomentOutbox(file: file).items, box.items)
        XCTAssertNotNil(box.item(item.postID))
        box.remove(item.id)
        XCTAssertEqual(box.items.map(\.isDeletion), [true], "可能已经传上去了，要告诉服务器删掉")
        XCTAssertNil(box.item(item.postID))
        box.clear()
        XCTAssertTrue(MomentOutbox(file: file).items.isEmpty)
    }

    func testComposeNeedsPeople() {
        var compose = MomentCompose()
        XCTAssertTrue(compose.isEmpty)
        compose.text = "  \n"
        XCTAssertTrue(compose.isEmpty)
        compose.text = "好"
        XCTAssertFalse(compose.isEmpty)
        compose.scope = .only
        XCTAssertTrue(compose.needsPeople)
        compose.people = ["a"]
        XCTAssertFalse(compose.needsPeople)
    }

    func testTimes() {
        let calendar = Calendar.current, noon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 12))!
        func ago(_ seconds: TimeInterval) -> String { momentAgo(noon.addingTimeInterval(-seconds), now: noon) }
        XCTAssertEqual([ago(5), ago(1500), ago(7200), ago(86_400), ago(3 * 86_400)], ["刚刚", "25 分钟前", "2 小时前", "昨天", "3 天前"])
        XCTAssertEqual(ago(15 * 3600), "昨天")
        XCTAssertEqual(ago(24 * 86_400), "12月3日")
        XCTAssertEqual(ago(400 * 86_400), "2025年11月22日")
    }

    /// 照片重新编码后不带位置
    func testPhotosLoseLocation() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 40)).image { UIColor.gray.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 60, height: 40)) }
        let data = NSMutableData()
        let target = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(target, try XCTUnwrap(image.cgImage), [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 1.5, kCGImagePropertyGPSLongitude: 2.5]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        func place(_ data: Data) -> Any? { CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }?[kCGImagePropertyGPSDictionary] }
        XCTAssertNotNil(place(data as Data))
        let encoded = try XCTUnwrap(MomentImage.encode(data as Data, maxPixel: 1800))
        XCTAssertNil(place(encoded.data))
        XCTAssertEqual(encoded.sha, MomentImage.sha(encoded.data))
    }

    /// 横图、竖图、特别长的图都不会撑满整页
    func testSinglePhotoSize() {
        func size(_ w: Int, _ h: Int) -> CGSize { MomentContent.single(.init(sha: "", thumb: "", w: w, h: h)) }
        XCTAssertEqual(size(1200, 900).width, 190)
        XCTAssertEqual(size(900, 1200).height, 220)
        XCTAssertLessThanOrEqual(size(5000, 100).width, 190)
        XCTAssertGreaterThan(size(100, 5000).width, 100)
    }
}
