// Draws VoicePilot's app icon: a waveform on an indigo-to-violet squircle.
// Run: swift scripts/make-icon.swift Resources/AppIcon.icns
import AppKit

let out = CommandLine.arguments.dropFirst().first ?? "AppIcon.icns"
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("VoicePilot.iconset")
try? FileManager.default.removeItem(at: tmp)
try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  let s = CGFloat(px)
  // Apple's icon grid: the shape fills ~80% of the canvas, leaving room for the shadow.
  let inset = s * 0.1
  let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
  let shape = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
  NSGraphicsContext.current?.saveGraphicsState()
  let shadow = NSShadow()
  shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
  shadow.shadowBlurRadius = s * 0.02
  shadow.shadowOffset = NSSize(width: 0, height: -s * 0.01)
  shadow.set()
  NSColor.black.setFill()
  shape.fill()
  NSGraphicsContext.current?.restoreGraphicsState()
  NSGradient(colors: [NSColor(srgbRed: 0.27, green: 0.30, blue: 0.93, alpha: 1), NSColor(srgbRed: 0.62, green: 0.29, blue: 0.95, alpha: 1)])!
    .draw(in: shape, angle: -60)
  // Waveform bars.
  let heights: [CGFloat] = [0.22, 0.42, 0.62, 0.36, 0.52, 0.28]
  let barW = rect.width * 0.075, gap = rect.width * 0.05
  let total = CGFloat(heights.count) * barW + CGFloat(heights.count - 1) * gap
  var x = rect.midX - total / 2
  NSColor.white.setFill()
  for h in heights {
    let bh = rect.height * h
    NSBezierPath(roundedRect: NSRect(x: x, y: rect.midY - bh / 2, width: barW, height: bh), xRadius: barW / 2, yRadius: barW / 2).fill()
    x += barW + gap
  }
  NSGraphicsContext.restoreGraphicsState()
  return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
  try! draw(px).write(to: tmp.appendingPathComponent("icon_\(name).png"))
}
try! draw(1024).write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + ".png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", tmp.path, "-o", out]
try! p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "wrote \(out)" : "iconutil failed")
