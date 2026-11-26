// Draws the LaunchOSorter app icon (1024x1024 PNG): a white launcher squircle with a 3x3 grid of
// colored tiles in hue order (red → purple), i.e. a sorted launcher.
// Usage: swift icon.swift <output.png>

import AppKit

let size: CGFloat = 1024
let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// macOS icon grid: 824pt body centered in 1024 canvas, continuous-corner radius ~185.
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.shadowBlurRadius = 24
shadow.set()
NSColor.white.setFill()
shape.fill()
NSGraphicsContext.restoreGraphicsState()

// Soft white-to-light-gray body, like the system Apps and LaunchOS icons.
NSGradient(colors: [NSColor(white: 0.93, alpha: 1), NSColor(white: 1.0, alpha: 1)])!
    .draw(in: shape, angle: 90)

// Apple system colors, sorted by hue, in reading order (top-left first).
let colors: [NSColor] = [
    NSColor(red: 1.00, green: 0.23, blue: 0.19, alpha: 1), // red
    NSColor(red: 1.00, green: 0.58, blue: 0.00, alpha: 1), // orange
    NSColor(red: 1.00, green: 0.80, blue: 0.00, alpha: 1), // yellow
    NSColor(red: 0.20, green: 0.78, blue: 0.35, alpha: 1), // green
    NSColor(red: 0.00, green: 0.78, blue: 0.75, alpha: 1), // mint
    NSColor(red: 0.19, green: 0.69, blue: 0.78, alpha: 1), // teal
    NSColor(red: 0.00, green: 0.48, blue: 1.00, alpha: 1), // blue
    NSColor(red: 0.35, green: 0.34, blue: 0.84, alpha: 1), // indigo
    NSColor(red: 0.69, green: 0.32, blue: 0.87, alpha: 1), // purple
]

let tile: CGFloat = 176
let gap: CGFloat = 64
let origin = body.midX - (3 * tile + 2 * gap) / 2
for row in 0..<3 {
    for col in 0..<3 {
        let rect = NSRect(x: origin + CGFloat(col) * (tile + gap),
                          y: origin + CGFloat(2 - row) * (tile + gap),
                          width: tile, height: tile)
        let path = NSBezierPath(roundedRect: rect, xRadius: 48, yRadius: 48)
        let base = colors[row * 3 + col]
        // Slight top highlight so tiles read as app icons, not flat squares.
        NSGradient(colors: [base.blended(withFraction: 0.12, of: .black)!,
                            base.blended(withFraction: 0.15, of: .white)!])!
            .draw(in: path, angle: 90)
    }
}

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
