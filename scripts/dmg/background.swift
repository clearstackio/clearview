// Draws the disk image's window background: ClearView on the left, Applications on the right, an arrow between.
// Usage: swift background.swift <out.png> <out@2x.png>. Matches settings.py: 660x400 points, icons at y 190.
import AppKit

func draw(scale: CGFloat, to path: String) {
    let size = NSSize(width: 660, height: 400)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                               pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                               bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Soft vertical gradient, light enough for Finder's dark labels.
    NSGradient(starting: NSColor(calibratedRed: 0.97, green: 0.97, blue: 0.98, alpha: 1),
               ending: NSColor(calibratedRed: 0.90, green: 0.92, blue: 0.95, alpha: 1))!
        .draw(in: NSRect(origin: .zero, size: size), angle: -90)

    // Arrow between the icons (icons sit at x 170 and 490, y 190 from the top; AppKit's y runs up).
    let y = size.height - 190
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 262, y: y))
    arrow.line(to: NSPoint(x: 388, y: y))
    arrow.lineWidth = 5
    arrow.lineCapStyle = .round
    let tint = NSColor(calibratedRed: 0.20, green: 0.45, blue: 0.85, alpha: 0.85)
    tint.setStroke()
    arrow.stroke()
    let head = NSBezierPath()
    head.move(to: NSPoint(x: 372, y: y + 16))
    head.line(to: NSPoint(x: 396, y: y))
    head.line(to: NSPoint(x: 372, y: y - 16))
    head.lineWidth = 5
    head.lineCapStyle = .round
    head.lineJoinStyle = .round
    head.stroke()

    let style = NSMutableParagraphStyle()
    style.alignment = .center
    let text = NSAttributedString(string: "Drag ClearView to Applications", attributes: [
        .font: NSFont.systemFont(ofSize: 17, weight: .medium),
        .foregroundColor: NSColor(calibratedWhite: 0.25, alpha: 1),
        .paragraphStyle: style,
    ])
    text.draw(in: NSRect(x: 0, y: 70, width: size.width, height: 26))

    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let args = CommandLine.arguments
guard args.count == 3 else { fputs("usage: background.swift <out.png> <out@2x.png>\n", stderr); exit(1) }
draw(scale: 1, to: args[1])
draw(scale: 2, to: args[2])
