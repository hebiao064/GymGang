import AppKit
let names: [(String, String)] = [("A", "杠铃片 G"), ("B", "双 G 哑铃"), ("C", "一起举"), ("D", "彩色杠铃片"), ("E", "酷壶铃")]
func bitmap(_ w: Int, _ h: Int, alpha: Bool, _ draw: (CGContext) -> Void) -> Data {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false); ctx.interpolationQuality = .high
    draw(ctx); return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}
func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, center x: CGFloat, y: CGFloat) {
    let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
    a.draw(at: NSPoint(x: x - a.size().width / 2, y: y))
}
func icon(_ i: NSImage, _ r: NSRect) {
    NSGraphicsContext.saveGraphicsState(); NSBezierPath(roundedRect: r, xRadius: r.width * 0.225, yRadius: r.width * 0.225).addClip(); i.draw(in: r); NSGraphicsContext.restoreGraphicsState()
}
var images: [NSImage] = []
for (k, _) in names {
    let svg = NSImage(contentsOf: URL(fileURLWithPath: "icon-\(k).svg"))!
    let png = bitmap(1024, 1024, alpha: false) { _ in svg.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024)) }
    try! png.write(to: URL(fileURLWithPath: "icon-\(k).png")); images.append(NSImage(data: png)!)
}
for k in ["E-dark", "E-tinted", "F", "F-watch", "F-dark", "F-tinted"] {
    let svg = NSImage(contentsOf: URL(fileURLWithPath: "icon-\(k).svg"))!
    try! bitmap(1024, 1024, alpha: false) { _ in svg.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024)) }.write(to: URL(fileURLWithPath: "icon-\(k).png"))
}
let W = 2000, H = 860, col = 400
try! bitmap(W, H, alpha: false) { _ in
    NSColor.white.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
    NSColor(srgbRed: 0.91, green: 0.93, blue: 0.96, alpha: 1).setFill(); NSRect(x: 0, y: 190, width: W, height: 190).fill()
    NSColor(srgbRed: 0.07, green: 0.08, blue: 0.11, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: W, height: 190).fill()
    for (n, (k, title)) in names.enumerated() {
        let x = CGFloat(n * col + col / 2)
        icon(images[n], NSRect(x: x - 155, y: 480, width: 310, height: 310)); text("\(k)  \(title)", 32, .semibold, .black, center: x, y: 415)
        icon(images[n], NSRect(x: x - 60, y: 240, width: 120, height: 120)); text("GymGang", 22, .medium, .black, center: x, y: 204)
        icon(images[n], NSRect(x: x - 60, y: 50, width: 120, height: 120)); text("GymGang", 22, .medium, .white, center: x, y: 14)
    }
}.write(to: URL(fileURLWithPath: "图标方案.png"))
