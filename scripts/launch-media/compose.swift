import AppKit

// Composes the launch video's frames (3840×2160 PNG): intro card, captioned screenshots, closing card.
// usage: compose <screenshots dir> <app icon 1024 px PNG> <output dir>   (run by make.sh)
// Every claim on a card must match README.md and docs/decisions.md.
let W: CGFloat = 3840, H: CGFloat = 2160
let media = CommandLine.arguments[1], icon = CommandLine.arguments[2], out = CommandLine.arguments[3]
func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
let ink = color(0x0E1724), accent = color(0x1E3A5F), white = NSColor.white, muted = color(0xA9B6C4), green = color(0x4ADE80)
func mono(_ size: CGFloat, _ weight: NSFont.Weight = .medium) -> NSFont {
    NSFont(name: "JetBrainsMonoNerdFont-Medium", size: size) ?? .monospacedSystemFont(ofSize: size, weight: weight)
}
func sans(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont { .systemFont(ofSize: size, weight: weight) }

func render(_ name: String, _ draw: () -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(starting: ink, ending: accent)!.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: 70)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
/// Draws text centred on x at baseline-ish y (from the top).
func text(_ s: String, _ font: NSFont, _ c: NSColor, y: CGFloat, x: CGFloat = W / 2, align: NSTextAlignment = .center, kern: CGFloat = 0) {
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: c, .kern: kern]
    let size = (s as NSString).size(withAttributes: attrs)
    let left = align == .center ? x - size.width / 2 : x
    (s as NSString).draw(at: NSPoint(x: left, y: H - y - size.height), withAttributes: attrs)
}
/// The app icon's rounded tile (the source PNG has a light, opaque margin around it).
func drawIcon(_ r: NSRect) {
    let img = NSImage(contentsOfFile: icon)!
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: r, xRadius: r.width * 0.225, yRadius: r.width * 0.225).addClip()
    let k = img.size.width / 1024 // the image's points per source pixel
    let tile = NSRect(x: 112 * k, y: (1024 - 916) * k, width: 804 * k, height: 804 * k) // from the bottom
    img.draw(in: r, from: tile, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
}
func image(_ file: String) -> NSImage { NSImage(contentsOfFile: "\(media)/\(file)")! }
/// Draws an image to fit a box given from the top, keeping its aspect ratio; returns where it went.
@discardableResult func place(_ img: NSImage, in box: NSRect) -> NSRect {
    let rep = img.representations.first!
    let iw = CGFloat(rep.pixelsWide), ih = CGFloat(rep.pixelsHigh)
    let scale = min(box.width / iw, box.height / ih)
    let w = iw * scale, h = ih * scale
    let r = NSRect(x: box.midX - w / 2, y: H - box.minY - box.height / 2 - h / 2, width: w, height: h)
    img.draw(in: r)
    return r
}

render("00-intro") {
    drawIcon(NSRect(x: W / 2 - 240, y: H - 400 - 480, width: 480, height: 480))
    text("ClearView", sans(250, .bold), white, y: 960)
    text("See every server you run, from your menu bar.", sans(110, .medium), muted, y: 1290)
    text("macOS  ·  plain SSH  ·  nothing installed on your servers", mono(64), green, y: 1500, kern: 1)
}

let scenes: [(String, String, String)] = [
    ("fleet-dark.png", "FLEET", "One glance tells you which machine needs you."),
    ("containers-dark.png", "CONTAINERS", "Docker containers, on every server that runs Docker."),
    ("node-dark.png", "DETAIL", "CPU, memory, disks, VMs and failed units."),
    ("node-history-dark.png", "HISTORY", "Charts from 15 minutes to 24 hours."),
    ("node-agents-dark.png", "AI AGENTS", "Claude Code, Codex, Pi and Antigravity sessions. MCP servers."),
]
for (index, scene) in scenes.enumerated() {
    render(String(format: "%02d-scene", index + 1)) {
        text(scene.1, mono(64), green, y: 100, kern: 6)
        text(scene.2, sans(118, .semibold), white, y: 190)
        place(image(scene.0), in: NSRect(x: 80, y: 380, width: W - 160, height: H - 380 - 10))
    }
}

render("06-scene") {
    text("MENU BAR", mono(64), green, y: 100, kern: 6)
    text("Always one click away. Light or dark.", sans(118, .semibold), white, y: 190)
    let window = place(image("fleet-light.png"), in: NSRect(x: 120, y: 400, width: W - 820, height: H - 400 - 30))
    // The menu bar panel, dropped over the window's right edge as it would hang from the menu bar.
    let panel = image("menu-dark.png").representations.first!
    let scale: CGFloat = 1.55
    let pw = CGFloat(panel.pixelsWide) * scale, ph = CGFloat(panel.pixelsHigh) * scale
    image("menu-dark.png").draw(in: NSRect(x: window.maxX - pw * 0.42, y: window.maxY - ph + 40, width: pw, height: ph))
}

render("07-outro") {
    drawIcon(NSRect(x: W / 2 - 170, y: H - 300 - 340, width: 340, height: 340))
    text("No agent on your servers. No sudo.", sans(150, .bold), white, y: 760)
    text("Your keys stay where they are.", sans(110, .medium), muted, y: 960)
    text("Open source  ·  GPL-3.0-or-later  ·  macOS 14+", mono(64), green, y: 1240, kern: 1)
    text("github.com/clearstackio/clearview", mono(96), white, y: 1400)
}
