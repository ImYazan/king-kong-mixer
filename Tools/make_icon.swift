// Draws the app icon (a gorilla on a rounded square) into an .iconset folder.
import AppKit

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func draw(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let inset = s * 0.1
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let bg = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    NSGradient(starting: NSColor(calibratedRed: 0.36, green: 0.30, blue: 0.95, alpha: 1),
               ending: NSColor(calibratedRed: 0.10, green: 0.62, blue: 0.98, alpha: 1))!
        .draw(in: bg, angle: -90)

    // A big gorilla, drawn with the system emoji font.
    let gorilla = NSAttributedString(string: "\u{1F98D}", attributes: [.font: NSFont(name: "Apple Color Emoji", size: rect.height * 0.62)!])
    let g = gorilla.size()
    gorilla.draw(at: NSPoint(x: rect.midX - g.width / 2, y: rect.midY - g.height / 2 - rect.height * 0.02))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try! draw(size: base).write(to: URL(fileURLWithPath: "\(outDir)/icon_\(base)x\(base).png"))
    try! draw(size: base * 2).write(to: URL(fileURLWithPath: "\(outDir)/icon_\(base)x\(base)@2x.png"))
}
