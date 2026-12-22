// Draws the Munshi mark and writes the logo SVG, PNGs and Resources/AppIcon.icns.
// The म is drawn from our own strokes (no font outlines), so the mark carries no font licence.
// Run: swift scripts/make_icon.swift   (from the repository root)
import AppKit

let S: CGFloat = 1024
let ink1 = "#3B41C5", ink2 = "#141852", saffron = "#F6A623", paper = "#FFFFFF"

// Geometry on a 1024 canvas, y pointing down (as in SVG).
let tile = CGRect(x: 100, y: 100, width: 824, height: 824), radius: CGFloat = 185
let weight: CGFloat = 66
struct Stroke { let d: String; let color: String; let build: (CGMutablePath) -> Void }
let strokes: [Stroke] = [
    // Left limb: down from the headline, then across to the stem.
    Stroke(d: "M 404 380 L 404 566 L 636 566", color: paper) { p in
        p.move(to: .init(x: 404, y: 380)); p.addLine(to: .init(x: 404, y: 566)); p.addLine(to: .init(x: 636, y: 566)) },
    // The hooked tail below the corner.
    Stroke(d: "M 404 566 C 352 584 344 642 372 668", color: paper) { p in
        p.move(to: .init(x: 404, y: 566))
        p.addCurve(to: .init(x: 372, y: 668), control1: .init(x: 352, y: 584), control2: .init(x: 344, y: 642)) },
    // Stem.
    Stroke(d: "M 636 380 L 636 740", color: paper) { p in
        p.move(to: .init(x: 636, y: 380)); p.addLine(to: .init(x: 636, y: 740)) },
    // Headline (shirorekha): the scribe's line, in saffron.
    Stroke(d: "M 300 360 L 724 360", color: saffron) { p in
        p.move(to: .init(x: 300, y: 360)); p.addLine(to: .init(x: 724, y: 360)) },
]
// Four-point spark for "polish".
func spark(cx: CGFloat, cy: CGFloat, r: CGFloat) -> (String, CGPath) {
    let k: CGFloat = 0.22
    let pts: [(CGFloat, CGFloat)] = [(0, -r), (k*r, -k*r), (r, 0), (k*r, k*r), (0, r), (-k*r, k*r), (-r, 0), (-k*r, -k*r)]
    let p = CGMutablePath(); var d = ""
    for (i, (x, y)) in pts.enumerated() {
        let pt = CGPoint(x: cx + x, y: cy + y)
        if i == 0 { p.move(to: pt); d += "M \(pt.x) \(pt.y)" } else { p.addLine(to: pt); d += " L \(pt.x) \(pt.y)" }
    }
    p.closeSubpath(); d += " Z"
    return (d, p)
}
let (sparkD, sparkPath) = spark(cx: 772, cy: 252, r: 58)

func color(_ hex: String) -> CGColor {
    let v = Int(hex.dropFirst(), radix: 16)!
    return CGColor(srgbRed: CGFloat(v >> 16 & 255)/255, green: CGFloat(v >> 8 & 255)/255, blue: CGFloat(v & 255)/255, alpha: 1)
}

// SVG (the master logo file).
let svg = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
  <title>Munshi</title>
  <defs>
    <linearGradient id="ink" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="\(ink1)"/><stop offset="1" stop-color="\(ink2)"/>
    </linearGradient>
  </defs>
  <rect x="100" y="100" width="824" height="824" rx="\(radius)" fill="url(#ink)"/>
  <g fill="none" stroke-width="\(weight)" stroke-linecap="round" stroke-linejoin="round">
\(strokes.map { "    <path d=\"\($0.d)\" stroke=\"\($0.color)\"/>" }.joined(separator: "\n"))
  </g>
  <path d="\(sparkD)" fill="\(saffron)"/>
</svg>

"""
try! svg.write(toFile: "design/logo/munshi-icon.svg", atomically: true, encoding: .utf8)

// The bare mark, for light backgrounds (documents, website): ink letter, saffron line and spark.
let mark = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="250 180 600 620" width="600" height="620">
  <title>Munshi</title>
  <g fill="none" stroke-width="\(weight)" stroke-linecap="round" stroke-linejoin="round">
\(strokes.map { "    <path d=\"\($0.d)\" stroke=\"\($0.color == paper ? ink2 : $0.color)\"/>" }.joined(separator: "\n"))
  </g>
  <path d="\(sparkD)" fill="\(saffron)"/>
</svg>

"""
try! mark.write(toFile: "design/logo/munshi-mark.svg", atomically: true, encoding: .utf8)

// Raster rendering at any size.
func render(_ px: Int) -> Data {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(px) / S
    ctx.translateBy(x: 0, y: CGFloat(px)); ctx.scaleBy(x: s, y: -s)   // y down, 1024 units
    ctx.setShouldAntialias(true)
    // Soft shadow under the tile, as macOS icons have.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
    ctx.addPath(CGPath(roundedRect: tile, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.setFillColor(color(ink2)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: tile, cornerWidth: radius, cornerHeight: radius, transform: nil)); ctx.clip()
    let grad = CGGradient(colorsSpace: cs, colors: [color(ink1), color(ink2)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: tile.origin, end: CGPoint(x: tile.maxX, y: tile.maxY), options: [])
    ctx.restoreGState()
    ctx.setLineWidth(weight); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    for st in strokes {
        let p = CGMutablePath(); st.build(p)
        ctx.addPath(p); ctx.setStrokeColor(color(st.color)); ctx.strokePath()
    }
    ctx.addPath(sparkPath); ctx.setFillColor(color(saffron)); ctx.fillPath()
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

try! render(1024).write(to: URL(fileURLWithPath: "design/logo/munshi-icon-1024.png"))
try! render(512).write(to: URL(fileURLWithPath: "design/logo/munshi-icon-512.png"))

// Menu-bar icon: the letter alone in black on transparent, used by the app as a template image
// (macOS recolours it for light and dark menu bars). 18 pt tall, plus @2x.
func renderMenuBar(_ px: Int) -> Data {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Glyph strokes span about x 267…757 and y 327…773 including round caps; fit that box with a small margin.
    let box = CGRect(x: 255, y: 315, width: 514, height: 470)
    let s = CGFloat(px) / max(box.width, box.height)
    ctx.translateBy(x: 0, y: CGFloat(px)); ctx.scaleBy(x: s, y: -s)
    ctx.translateBy(x: -box.minX + (max(box.width, box.height) - box.width) / 2,
                    y: -box.minY + (max(box.width, box.height) - box.height) / 2)
    ctx.setLineWidth(weight * 1.15); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
    for st in strokes { let p = CGMutablePath(); st.build(p); ctx.addPath(p); ctx.strokePath() }
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}
try! renderMenuBar(18).write(to: URL(fileURLWithPath: "Resources/MenuBarIcon.png"))
try! renderMenuBar(36).write(to: URL(fileURLWithPath: "Resources/MenuBarIcon@2x.png"))

// App icon: iconset → icns.
let set = "build/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: set)
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: URL(fileURLWithPath: "\(set)/icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: URL(fileURLWithPath: "\(set)/icon_\(base)x\(base)@2x.png"))
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", set, "-o", "Resources/AppIcon.icns"]
try! task.run(); task.waitUntilExit()
precondition(task.terminationStatus == 0, "iconutil failed")
print("Wrote design/logo/*, Resources/AppIcon.icns and Resources/MenuBarIcon(@2x).png")
