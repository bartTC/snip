// Draws the Snip app icon (1024 px PNG): graphite tile, white git branch, scissors cutting it.
// Usage: swift scripts/make-icon.swift out.png
import AppKit

let px = 1024
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let s = CGFloat(px)

// Tile on Apple's icon grid: 824 px body, 100 px margin.
let body = NSRect(x: 100, y: 100, width: s - 200, height: s - 200)
let tile = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowBlurRadius = 30
shadow.shadowOffset = NSSize(width: 0, height: -14)
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
shadow.set()
NSColor(white: 0.15, alpha: 1).setFill()
tile.fill()
NSGraphicsContext.restoreGraphicsState()
NSGradient(starting: NSColor(white: 0.30, alpha: 1), ending: NSColor(white: 0.11, alpha: 1))!.draw(in: tile, angle: -90)

let ink = NSColor(white: 0.95, alpha: 1)
ink.setStroke()
ink.setFill()
func line(_ points: [NSPoint]) {
    let p = NSBezierPath()
    p.lineWidth = 38
    p.lineCapStyle = .round
    p.move(to: points[0])
    for q in points.dropFirst() { p.line(to: q) }
    p.stroke()
}
func dot(_ c: NSPoint, _ r: CGFloat) {
    NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)).fill()
}

// Main line with two commits.
let mainX: CGFloat = 360
line([NSPoint(x: mainX, y: 270), NSPoint(x: mainX, y: 754)])
dot(NSPoint(x: mainX, y: 270), 50)
dot(NSPoint(x: mainX, y: 754), 50)

// Side branch leaving the main line, cut before its last commit.
let branch = NSBezierPath()
branch.lineWidth = 38
branch.lineCapStyle = .round
branch.move(to: NSPoint(x: mainX, y: 420))
branch.curve(to: NSPoint(x: 560, y: 600), controlPoint1: NSPoint(x: mainX, y: 540), controlPoint2: NSPoint(x: 480, y: 600))
branch.stroke()
// The cut-off end: a short stub and its commit, slightly displaced.
line([NSPoint(x: 690, y: 600), NSPoint(x: 730, y: 600)])
dot(NSPoint(x: 750, y: 600), 50)

// Scissors between the branch and its cut-off end.
let config = NSImage.SymbolConfiguration(pointSize: 230, weight: .bold)
if let symbol = NSImage(systemSymbolName: "scissors", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
    let size = symbol.size
    let white = NSImage(size: size, flipped: false) { r in
        symbol.draw(in: r)
        NSColor.white.set()
        r.fill(using: .sourceAtop)
        return true
    }
    NSGraphicsContext.saveGraphicsState()
    let t = NSAffineTransform()
    t.translateX(by: 625, yBy: 440)
    t.rotate(byDegrees: 90)
    t.concat()
    white.draw(in: NSRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
    NSGraphicsContext.restoreGraphicsState()
}

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
