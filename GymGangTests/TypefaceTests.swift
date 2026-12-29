import SwiftUI
import XCTest
@testable import GymGang

/// 字体和字体大小
@MainActor
final class TypefaceTests: XCTestCase {
    private var saved: (Typeface, TypeSize) = (.standard, .system)
    private let custom = Typeface.allCases.filter { $0 != .standard }

    override func setUp() { saved = (TypeSettings.shared.face, TypeSettings.shared.size); reset() }
    override func tearDown() { (TypeSettings.shared.face, TypeSettings.shared.size) = saved }
    private func reset() { (TypeSettings.shared.face, TypeSettings.shared.size) = (.standard, .system) }

    private func font(_ name: String, _ size: CGFloat = 100) throws -> UIFont { try XCTUnwrap(UIFont(name: name, size: size), "没有打包进来：\(name)") }
    private func width(_ text: String, _ font: UIFont) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }

    /// 没选过的人，用的就是系统原来的字体，一点都不变
    func testUntouchedIsExactlyTheSystemFont() {
        let styles: [(Font, Font.TextStyle)] = [
            (Font.GymGang::largeTitle, .largeTitle), (Font.GymGang::title, .title), (Font.GymGang::title2, .title2), (Font.GymGang::title3, .title3), (Font.GymGang::headline, .headline), (Font.GymGang::body, .body),
            (Font.GymGang::callout, .callout), (Font.GymGang::subheadline, .subheadline), (Font.GymGang::footnote, .footnote), (Font.GymGang::caption, .caption), (Font.GymGang::caption2, .caption2),
        ]
        for (font, style) in styles { XCTAssertEqual(font, .system(style), "\(style)") }
        XCTAssertEqual(Font.system(.body), Font.SwiftUICore::body, ".system(.body) 就是系统的 .body")
        XCTAssertEqual(Font.din(22, relativeTo: .title3), .custom("DINAlternate-Bold", size: 22, relativeTo: .title3))
        XCTAssertEqual(Font.din(fixed: 96), .custom("DINAlternate-Bold", fixedSize: 96))
        // 三位半，放不下就缩小；放得下就是原来的大小
        XCTAssertEqual(Font.din(fixed: 98, fitting: "102.5", in: 143), .custom("DINAlternate-Bold", fixedSize: 143 / (4 * 0.56 + 0.3)))
        XCTAssertEqual(Font.din(fixed: 98, fitting: "8", in: 96), .custom("DINAlternate-Bold", fixedSize: 98))
        XCTAssertEqual(Font.fixed(10, .semibold), .system(size: 10, weight: .semibold))
        XCTAssertEqual(Font.big(110, design: .rounded), .system(size: 110, weight: .bold, design: .rounded))
        XCTAssertEqual(Font.roundedLargeTitle, .system(.largeTitle, design: .rounded, weight: .bold))
    }

    func testSavedOnThisPhoneOnly() throws {
        let name = "TypefaceTests", defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let first = TypeSettings(defaults)
        XCTAssertEqual(first.face, .standard)
        XCTAssertEqual(first.size, .system)
        XCTAssertNil(defaults.object(forKey: TypeSettings.faceKey), "没选过就不写")
        (first.face, first.size) = (.serif, .extraLarge)
        let again = TypeSettings(defaults)
        XCTAssertEqual(again.face, .serif)
        XCTAssertEqual(again.size, .extraLarge)
        defaults.set("以后才有的字体", forKey: TypeSettings.faceKey)
        XCTAssertEqual(TypeSettings(defaults).face, .standard, "不认识的当默认")
        for key in [TypeSettings.faceKey, TypeSettings.sizeKey] { XCTAssertFalse(BackupPreferences.isIncluded(key), "不进备份，也不同步") }
    }

    /// 跟随系统时什么都不改；选了一档就盖住系统的
    func testSizeOverridesTheScene() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        defer { reset(); TypeBars.apply(.shared, to: scene) }
        TypeBars.apply(.shared, to: scene)
        XCTAssertFalse(scene.traitOverrides.contains(UITraitPreferredContentSizeCategory.self))
        XCTAssertEqual(scene.traitCollection.preferredContentSizeCategory, UIApplication.shared.preferredContentSizeCategory)
        for size in TypeSize.steps {
            TypeSettings.shared.size = size
            TypeBars.apply(.shared, to: scene)
            XCTAssertEqual(scene.traitCollection.preferredContentSizeCategory, size.category)
        }
        TypeSettings.shared.size = .system
        TypeBars.apply(.shared, to: scene)
        XCTAssertFalse(scene.traitOverrides.contains(UITraitPreferredContentSizeCategory.self), "改回跟随系统，不留痕迹")
        XCTAssertEqual(TypeSize.steps.compactMap(\.category), TypeSize.steps.compactMap(\.category).sorted(by: <))
    }

    /// 分享出去的图不跟着换
    func testSharedImagesKeepTheOldFont() {
        TypeSettings.shared.face = .rounded
        TypeSettings.shared.size = .extraLarge
        XCTAssertNotEqual(Font.GymGang::body, .system(.body))
        TypeSettings.asShared {
            XCTAssertEqual(Font.GymGang::body, .system(.body))
            XCTAssertEqual(Font.din(fixed: 96), .custom("DINAlternate-Bold", fixedSize: 96))
        }
        let changed = ImageExport.render(SampleText(), dark: true)?.pngData()
        XCTAssertNotNil(changed)
        reset()
        XCTAssertEqual(changed, ImageExport.render(SampleText(), dark: true)?.pngData())
    }

    /// 图的上下边缘不能多出一条黑线。真的成绩图有好几行字，高度不是整数
    func testSharedImagesHaveNoBlackEdge() throws {
        let card = MomentCard(name: "推日", sets: 17, seconds: 759, volumeKg: 9260, lift: "杠铃卧推", liftKey: "bench_press", equipment: "barbell", mode: "weightReps", weightKg: 77.5, reps: 8, isPounds: false)
        func edges(_ view: some View, _ name: String, line: UInt = #line) throws {
            let image = try XCTUnwrap(ImageExport.render(view, dark: false)?.cgImage), width = image.width, height = image.height
            var pixels = [UInt8](repeating: 0, count: width * height)
            let context = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            // 四条边上的每一点都得是底色
            func dark(_ points: some Sequence<(Int, Int)>) -> Int { points.count { pixels[$0.1 * width + $0.0] < 200 } }
            let sides = [dark((0..<width).map { ($0, 0) }), dark((0..<width).map { ($0, height - 1) }), dark((0..<height).map { (0, $0) }), dark((0..<height).map { (width - 1, $0) })]
            XCTAssertEqual(sides, [0, 0, 0, 0], "\(name)：上、下、左、右边上的黑点，图是 \(width)×\(height)", line: line)
        }
        for unit in [WeightUnit.kg, .lb] {
            for name in ["推日", "Push day with a very long name that needs two lines"] {
                var card = card
                card.name = name
                try edges(MomentPoster(card: card, person: .init(id: "a", name: "测试员"), date: Date(timeIntervalSince1970: 0), avatar: nil, link: URL(string: "https://example.com"), unit: unit), "\(name) \(unit)")
            }
        }
        for height in [100.0, 100.1, 100.5, 100.9] { try edges(Color.white.frame(width: 60, height: height), "高 \(height)") }
    }

    /// 中文、英文和数字都要换，不能有一半还是系统字体
    func testFontsCoverTheApp() throws {
        let names = ExerciseCatalog.items.map(\.name).joined() + "第组次共磅公斤训练动作库朋友圈我的设置结束休息完成跳过" + "0123456789.:×−+/kglbRPEABCxyz，。、「」（）？！：·…“”"
        for face in custom {
            for bold in [false, true] {
                let file = try XCTUnwrap(face.file(bold: bold)), ct = try font(file) as CTFont
                XCTAssertEqual(CTFontCopyPostScriptName(ct) as String, file)
                let missing = Set(names).filter { character in
                    var units = Array(String(character).utf16), glyphs = [CGGlyph](repeating: 0, count: units.count)
                    return !CTFontGetGlyphsForCharacters(ct, &units, &glyphs, units.count)
                }
                XCTAssertTrue(missing.isEmpty, "\(file) 缺 \(missing.sorted().map(String.init).joined())")
            }
        }
    }

    /// 数字等宽：跳秒、加重量时不晃
    func testDigitsHaveOneWidth() throws {
        for face in Typeface.allCases {
            for name in Set([face.numberFile, face.file(bold: false) ?? face.numberFile]) {
                let font = try font(name), one = width("0", font)
                for digit in "123456789" { XCTAssertEqual(width(String(digit), font), one, accuracy: 0.01, "\(name) 的 \(digit)") }
                for text in ["1:11", "4:47", "7:41", "0:00"] { XCTAssertEqual(width(text, font), width("8:88", font), accuracy: 0.01, "\(name) \(text)") }
            }
        }
    }

    /// 行高和系统字体差不多，按钮和卡片不会被撑高
    func testLinesAreAsTallAsBefore() throws {
        for face in custom {
            for bold in [false, true] {
                let font = try font(XCTUnwrap(face.file(bold: bold)), 17)
                XCTAssertEqual(font.lineHeight, UIFont.systemFont(ofSize: 17).lineHeight, accuracy: 0.2, font.fontName)
            }
        }
    }

    /// 训练页的重量和次数：哪种字体、哪档大小、几位数都放得下，不压到单位和按钮
    func testBigNumbersFitTheirBoxes() throws {
        for face in Typeface.allCases {
            for size in TypeSize.allCases {
                (TypeSettings.shared.face, TypeSettings.shared.size) = (face, size)
                for screen in [375.0, 393, 440] {
                    let weightRoom = screen - 28 - 8 - 136 - 16 - 44, repsRoom = 136.0 - 16 - 24
                    for (room, texts) in [(weightRoom, ["0", "60", "135", "62.5", "102.5", "227.5", "1000"]), (weightRoom - 22, ["2.5", "22.5"]), (repsRoom, ["8", "12", "100", "999"])] {
                        for text in texts {
                            for height in [62.0, 98] {
                                let points = try points(of: .din(fixed: height, fitting: text, in: room)), drawn = try font(face.numberFile, points)
                                XCTAssertLessThanOrEqual(width(text, drawn), room, "\(face) \(size) \(text) 太宽")
                                XCTAssertLessThanOrEqual(drawn.capHeight, height * 0.88, "\(face) \(size) \(text) 太高，会贴到加减按钮")
                                XCTAssertGreaterThan(points, 20, "\(face) \(size) \(text) 太小")
                            }
                        }
                    }
                }
            }
        }
    }

    /// 休息那一圈：小圆盘、最大一档也不会变成省略号
    func testRestTimeFitsTheDial() throws {
        for face in Typeface.allCases {
            for step in TypeSize.allCases {
                (TypeSettings.shared.face, TypeSettings.shared.size) = (face, step)
                for dial in [138.0, 200, 236, 284] {
                    let drawn = try font(face.numberFile, points(of: .din(fixed: dial * 0.295)))
                    XCTAssertLessThanOrEqual(width("1:30", drawn), dial * 0.7, "\(face) \(step) 平时不用缩小")
                    XCTAssertLessThanOrEqual(width("1:00:00", drawn) * 0.5, dial * 0.7, "\(face) \(step) 一小时也放得下")
                }
            }
        }
    }

    /// 半粗和粗体要落到粗的那一份，字号要跟着设置变
    @available(iOS 26.0, *)
    func testWeightsAndSizesResolve() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("系统太旧，查不到实际用的字体") }
        func resolved(_ font: Font, _ size: DynamicTypeSize = .large) -> CTFont {
            var values = EnvironmentValues()
            values.dynamicTypeSize = size
            return font.resolve(in: values.fontResolutionContext).ctFont
        }
        func name(_ font: Font) -> String { CTFontCopyPostScriptName(resolved(font)) as String }
        for face in custom {
            TypeSettings.shared.face = face
            XCTAssertEqual(name(Font.GymGang::body), face.file(bold: false))
            XCTAssertEqual(name(Font.GymGang::headline), face.file(bold: true))
            for weight in [Font.Weight.semibold, .bold] { XCTAssertEqual(name(Font.GymGang::title.weight(weight)), face.file(bold: true), "\(face) \(weight)") }
            XCTAssertEqual(name(Font.GymGang::title3.bold()), face.file(bold: true))
            XCTAssertEqual(name(Font.GymGang::subheadline.monospacedDigit()), face.file(bold: false))
            let sizes = TypeSize.steps.compactMap { $0.category.flatMap(DynamicTypeSize.init) }.map { CTFontGetSize(resolved(Font.GymGang::body, $0)) }
            XCTAssertEqual(sizes, sizes.sorted())
            XCTAssertEqual(Set(sizes).count, TypeSize.steps.count, "每一档都看得出差别：\(sizes)")
        }
    }

    /// Font 里没有公开字号，从描述里读
    private func points(of font: Font) throws -> CGFloat {
        guard #available(iOS 26.0, *) else { throw XCTSkip("系统太旧，查不到实际用的字体") }
        return CTFontGetSize(font.resolve(in: EnvironmentValues().fontResolutionContext).ctFont)
    }
}

private struct SampleText: View {
    var body: some View {
        VStack {
            Text("杠铃卧推 60 kg × 10").font(Font.GymGang::title)
            Text("102.5").font(.din(fixed: 60))
        }
        .padding()
    }
}
