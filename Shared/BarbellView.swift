import SwiftUI

/// 是不是连着变：连点、按住不放时动画要短，马上追到最新的，不排队
@MainActor
final class Pace {
    private var last = Date.distantPast
    func isQuick() -> Bool {
        defer { last = Date() }
        return Date().timeIntervalSince(last) < 0.3
    }
}

/// 正面看的一根杠铃：片的大小和厚度按真实比例，大的在里面。重量变了，新加的片从两边滑进来
struct BarbellView: View {
    /// 单侧的片，从大到小
    let plates: [Double]
    var isPounds = false
    /// 高度够时在片上写数字
    var showsNumbers = true
    var ink = Color.plate
    var metal = Color.sleeve
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pace = Pace()

    private struct Disc: Identifiable {
        let id: String
        let plate: Double
        let x, width, height: CGFloat
    }

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width, H = geo.size.height, sleeve = W * 0.31, collar = max(2.5, H * 0.05), gap = max(1.2, H * 0.02)
            let discs = layout(H: H, room: sleeve - H * 0.07)
            ZStack(alignment: .topLeading) {
                rod(x: 0, width: sleeve, height: max(3.5, H * 0.1), H: H, radius: 0.3)
                rod(x: W - sleeve, width: sleeve, height: max(3.5, H * 0.1), H: H, radius: 0.3)
                rod(x: sleeve, width: W - 2 * sleeve, height: max(2, H * 0.05), H: H, radius: 0)
                rod(x: sleeve, width: collar, height: H * 0.24, H: H, radius: 0.1)
                rod(x: W - sleeve - collar, width: collar, height: H * 0.24, H: H, radius: 0.1)
                ForEach(discs) { disc in
                    face(disc, H: H).offset(x: sleeve - gap - disc.x - disc.width, y: (H - disc.height) / 2)
                        .transition(.offset(x: -50).combined(with: .opacity))
                    face(disc, H: H).offset(x: W - sleeve + gap + disc.x, y: (H - disc.height) / 2)
                        .transition(.offset(x: 50).combined(with: .opacity))
                }
            }
            .frame(width: W, height: H, alignment: .topLeading)
        }
        .transaction(value: plates) {
            let isQuick = pace.isQuick()
            $0.animation = reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled ? nil : .snappy(duration: isQuick ? 0.14 : 0.36, extraBounce: isQuick ? 0 : 0.05)
        }
        .accessibilityHidden(true)
    }

    private func rod(x: CGFloat, width: CGFloat, height: CGFloat, H: CGFloat, radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: height * radius).fill(metal).frame(width: max(0, width), height: height).offset(x: x, y: (H - height) / 2)
    }

    private func face(_ disc: Disc, H: CGFloat) -> some View {
        let text = PlateRack.text(disc.plate), size = min(13, disc.width * 1.5 / (text.contains(".") ? 2.6 : CGFloat(text.count)))
        return RoundedRectangle(cornerRadius: min(5, disc.width * 0.32, disc.height * 0.2)).fill(ink)
            .overlay {
                if showsNumbers, H >= 76, size >= 8 { Text(text).font(.system(size: size, weight: .bold)).foregroundStyle(Color.page).fixedSize() }
            }
            .frame(width: disc.width, height: disc.height)
    }

    /// 片太多放不下时整体压薄
    private func layout(H: CGFloat, room: CGFloat) -> [Disc] {
        let gap = max(1.2, H * 0.024)
        let sizes = plates.map { PlateRack.size($0, isPounds: isPounds) }
        let total = sizes.reduce(0) { $0 + CGFloat($1.thickness) * H + gap }
        let scale = total > 0 ? min(1, max(0, room) / total) : 1
        var x: CGFloat = 0, seen: [Double: Int] = [:]
        return zip(plates, sizes).map { plate, size in
            seen[plate, default: 0] += 1
            let width = CGFloat(size.thickness) * H * scale
            defer { x += width + gap * scale }
            return Disc(id: "\(plate)-\(seen[plate]!)", plate: plate, x: x, width: width, height: CGFloat(size.diameter) * H)
        }
    }
}
