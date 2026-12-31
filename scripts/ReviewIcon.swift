// Pear Review artwork. Rebuild the checked-in macOS icon with xcrun swift scripts/ReviewIcon.swift.
import AppKit
import Foundation

let root = URL(fileURLWithPath: "Pearcleaner/Resources/Assets.xcassets/ReviewIcon.appiconset", isDirectory: true)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((rgb >> 16) & 255)/255, green: CGFloat((rgb >> 8) & 255)/255,
            blue: CGFloat(rgb & 255)/255, alpha: alpha)
}
func shape(_ rect: NSRect, corner: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner)
}
func paint(_ size: Int) {
    let mark = shape(NSRect(x: 96, y: 96, width: 832, height: 832), corner: 192)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.shadowBlurRadius = 22
    shadow.shadowColor = color(0x071530, 0.32)
    shadow.set()
    color(0x0c437f).setFill()
    mark.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [color(0x21bfb9), color(0x0b748d), color(0x113865)])!.draw(in: mark, angle: -64)
    color(0xffffff, 0.38).setStroke()
    mark.lineWidth = 5
    mark.stroke()
    let sheet = shape(NSRect(x: 235, y: 252, width: 455, height: 544), corner: 66)
    NSGradient(starting: color(0xe3f7ff), ending: color(0xffffff))!.draw(in: sheet, angle: 82)
    for (i,w) in [277,200,108].enumerated() where i != 2 || size > 32 {
        color(i == 0 ? 0x104c77 : 0x77adb9).setFill()
        shape(NSRect(x: 317, y: 645-i*99, width: w, height: size > 32 ? 45 : 56), corner: 23).fill()
    }
    let stem = NSBezierPath()
    stem.move(to: NSPoint(x: 702, y: 301))
    stem.line(to: NSPoint(x: 793, y: 211))
    stem.lineWidth = 95
    stem.lineCapStyle = .round
    color(0x94ffe4).setStroke()
    stem.stroke()
    let glass = NSBezierPath(ovalIn: NSRect(x: 444, y: 242, width: 320, height: 320))
    color(0x0a4764).setFill()
    glass.fill()
    glass.lineWidth = 61
    color(0x96ffe4).setStroke()
    glass.stroke()
    if size >= 32 {
        let tick = NSBezierPath()
        tick.move(to: NSPoint(x: 538, y: 400)); tick.line(to: NSPoint(x: 586, y: 352))
        tick.line(to: NSPoint(x: 674, y: 451)); tick.lineWidth = 39
        tick.lineCapStyle = .round; tick.lineJoinStyle = .round
        color(0xffffff).setStroke()
        tick.stroke()
    }
}
var images = [[String: String]]()
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        let graphics = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        let factor = CGFloat(pixels)/1024
        graphics.cgContext.scaleBy(x: factor, y: factor)
        paint(pixels)
        NSGraphicsContext.restoreGraphicsState()
        let size = "\(points)x\(points)"
        let file = "Review-\(points)@\(scale)x.png"
        try rep.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(file))
        images.append(["idiom": "mac", "size": size, "scale": "\(scale)x", "filename": file])
    }
}
let catalog: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: catalog, options: [.sortedKeys, .prettyPrinted]).write(to: root.appendingPathComponent("Contents.json"))
