import AppKit
let out = CommandLine.arguments[1]
func eased(_ c0: NSColor, _ c1: NSColor) -> NSGradient {
  var cols: [NSColor] = [], locs: [CGFloat] = []
  for i in 0...8 { let t = CGFloat(i)/8; let e = t*t*(3-2*t); cols.append(c0.blended(withFraction: e, of: c1)!); locs.append(t) }
  return NSGradient(colors: cols, atLocations: &locs, colorSpace: .deviceRGB)!
}
func render(_ s: Int) -> NSBitmapImageRep {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: s, pixelsHigh: s, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  let k = CGFloat(s) / 1024
  let tr = NSAffineTransform(); tr.scale(by: k); tr.concat()
  // squircle body (824 grid, 100 margin)
  let body = NSRect(x: 100, y: 100, width: 824, height: 824)
  let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.35); shadow.shadowBlurRadius = 28; shadow.shadowOffset = NSSize(width: 0, height: -12)
  NSGraphicsContext.saveGraphicsState(); shadow.set()
  let bp = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
  NSColor.black.setFill(); bp.fill()
  NSGraphicsContext.restoreGraphicsState()
  eased(NSColor(calibratedRed: 0.20, green: 0.17, blue: 0.16, alpha: 1), NSColor(calibratedRed: 0.06, green: 0.05, blue: 0.05, alpha: 1)).draw(in: bp, angle: -90)
  // pedal box (wood plinth)
  let plinth = NSBezierPath(roundedRect: NSRect(x: 190, y: 250, width: 644, height: 120), xRadius: 26, yRadius: 26)
  eased(NSColor(calibratedRed: 0.36, green: 0.20, blue: 0.12, alpha: 1), NSColor(calibratedRed: 0.18, green: 0.09, blue: 0.05, alpha: 1)).draw(in: plinth, angle: -90)
  // three pedals
  let gold0 = NSColor(calibratedRed: 1.0, green: 0.90, blue: 0.62, alpha: 1)
  let gold1 = NSColor(calibratedRed: 0.72, green: 0.52, blue: 0.20, alpha: 1)
  for (i, x) in [262.0, 452.0, 642.0].enumerated() {
    let w: CGFloat = 120, top: CGFloat = i == 2 ? 700 : 760, bottom: CGFloat = i == 2 ? 330 : 330
    let p = NSBezierPath()
    // tapered pedal: narrow at the back (top), wider rounded foot (bottom)
    p.move(to: NSPoint(x: x + 30, y: top))
    p.line(to: NSPoint(x: x + w - 30, y: top))
    p.curve(to: NSPoint(x: x + w, y: bottom + 70), controlPoint1: NSPoint(x: x + w - 10, y: top - 120), controlPoint2: NSPoint(x: x + w, y: bottom + 200))
    p.curve(to: NSPoint(x: x, y: bottom + 70), controlPoint1: NSPoint(x: x + w, y: bottom - 25), controlPoint2: NSPoint(x: x, y: bottom - 25))
    p.curve(to: NSPoint(x: x + 30, y: top), controlPoint1: NSPoint(x: x, y: bottom + 200), controlPoint2: NSPoint(x: x + 10, y: top - 120))
    p.close()
    let ps = NSShadow(); ps.shadowColor = NSColor.black.withAlphaComponent(0.5); ps.shadowBlurRadius = 18; ps.shadowOffset = NSSize(width: 0, height: -10)
    NSGraphicsContext.saveGraphicsState(); ps.set(); gold1.setFill(); p.fill(); NSGraphicsContext.restoreGraphicsState()
    eased(gold0, gold1).draw(in: p, angle: 0)
    // highlight stripe
    let hl = NSBezierPath(roundedRect: NSRect(x: x + 36, y: bottom + 40, width: 14, height: top - bottom - 90), xRadius: 7, yRadius: 7)
    NSColor.white.withAlphaComponent(0.35).setFill(); hl.fill()
  }
  NSGraphicsContext.restoreGraphicsState()
  return rep
}
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for (s, name) in [(16,"16x16"),(32,"16x16@2x"),(32,"32x32"),(64,"32x32@2x"),(128,"128x128"),(256,"128x128@2x"),(256,"256x256"),(512,"256x256@2x"),(512,"512x512"),(1024,"512x512@2x")] {
  try! render(s).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
