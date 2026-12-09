// Renders the logo images from the app icon: assets/icon.png (256 px, transparent corners), site/favicon.png (64 px)
// and assets/social-preview.png (1280x640, upload in GitHub Settings → General → Social preview).
// Usage, from the repository root (<out> must exist):
//   swift scripts/launch-media/logo.swift App/Assets.xcassets/AppIcon.appiconset/icon_512x512_2x.png <out>
// It writes <out>/icon-256.png (copy to assets/icon.png), <out>/favicon-64.png (copy to site/favicon.png) and
// <out>/social-preview.png (run pngquant, then copy to assets/social-preview.png).
import AppKit
let src = NSImage(contentsOfFile: CommandLine.arguments[1])!
let out = CommandLine.arguments[2]
let srcRep = src.representations.first! as! NSBitmapImageRep
func iconPNG(size: Int, path: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let r = NSRect(x: 0, y: 0, width: size, height: size)
    NSBezierPath(roundedRect: r, xRadius: CGFloat(size) * 0.225, yRadius: CGFloat(size) * 0.225).addClip()
    let k = srcRep.size.width / 1024 // points per pixel of the 1024 px source
    srcRep.draw(in: r, from: NSRect(x: 112 * k, y: (1024 - 916) * k, width: 804 * k, height: 804 * k), operation: .copy, fraction: 1, respectFlipped: false, hints: nil)
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
iconPNG(size: 256, path: out + "/icon-256.png")
iconPNG(size: 64, path: out + "/favicon-64.png")
// Social preview 1280x640: icon, name, tagline on the site's navy.
let W = 1280, H = 640
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGradient(starting: NSColor(calibratedRed: 0.12, green: 0.23, blue: 0.37, alpha: 1), ending: NSColor(calibratedRed: 0.05, green: 0.09, blue: 0.16, alpha: 1))!.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)
let icon = NSImage(contentsOfFile: out + "/icon-256.png")!
icon.draw(in: NSRect(x: 120, y: 192, width: 256, height: 256))
func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, _ y: CGFloat) {
    NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]).draw(at: NSPoint(x: 440, y: y))
}
text("ClearView", 96, .bold, .white, 340)
text("See every server you run, from your menu bar.", 32, .regular, NSColor(white: 0.85, alpha: 1), 280)
text("macOS · plain SSH · no agents · no sudo", 26, .medium, NSColor(calibratedRed: 0.45, green: 0.85, blue: 0.55, alpha: 1), 220)
text("github.com/clearstackio/clearview", 22, .regular, NSColor(white: 0.65, alpha: 1), 150)
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/social-preview.png"))
