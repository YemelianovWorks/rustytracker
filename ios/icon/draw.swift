// Draws the app icon: an R made of pattern cells, with the playing row across it.
// Run `swift ios/icon/draw.swift ios/App/Assets.xcassets/AppIcon.appiconset`.
import AppKit
typealias C = NSColor
func c(_ h: Int, _ a: CGFloat = 1) -> C { C(srgbRed: CGFloat(h>>16&255)/255, green: CGFloat(h>>8&255)/255, blue: CGFloat(h&255)/255, alpha: a) }
let R = ["111110","110011","110011","111110","110110","110011","110011"]
func image(_ s: Int, _ draw: (CGContext) -> Void) -> CGImage {
  let x = CGContext(data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
  x.translateBy(x: 0, y: CGFloat(s)); x.scaleBy(x: CGFloat(s)/1024, y: -CGFloat(s)/1024); draw(x); return x.makeImage()! }
func fill(_ x: CGContext, _ r: CGRect, _ col: C, _ rad: CGFloat = 0) { x.setFillColor(col.cgColor); x.addPath(CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil)); x.fillPath() }
func back(_ x: CGContext, _ a: Int, _ b: Int) { let g = CGGradient(colorsSpace: nil, colors: [c(a).cgColor, c(b).cgColor] as CFArray, locations: [0,1])!; x.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 1024), options: []) }
func bevel(_ x: CGContext, _ r: CGRect, _ col: C, _ hi: C, _ lo: C, _ t: CGFloat) {
  fill(x, r, lo); x.setFillColor(hi.cgColor); x.move(to: r.origin); x.addLine(to: CGPoint(x: r.maxX, y: r.minY)); x.addLine(to: CGPoint(x: r.maxX-t, y: r.minY+t)); x.addLine(to: CGPoint(x: r.minX+t, y: r.maxY-t)); x.addLine(to: CGPoint(x: r.minX, y: r.maxY)); x.fillPath(); fill(x, r.insetBy(dx: t, dy: t), col) }
enum Look { case light, dark, tinted }
func icon(_ x: CGContext, _ look: Look) {
  switch look { case .light: back(x, 0x474b6e, 0x1f2036); case .dark: back(x, 0x1d1e30, 0x0a0a14); case .tinted: back(x, 0x000000, 0x000000) }
  let w: CGFloat = 114, h: CGFloat = 104, x0 = (1024-6*w)/2, y0 = (1024-7*h)/2, gray = look == .tinted
  fill(x, CGRect(x: 0, y: y0+3*h, width: 1024, height: h), gray ? c(0x4a4a4a) : c(0x5c63ad))
  for (r, l) in R.enumerated() { for (k, ch) in l.enumerated() where ch == "1" { let p = r == 3
    let q = CGRect(x: x0+CGFloat(k)*w, y: y0+CGFloat(r)*h, width: w, height: h)
    if gray { bevel(x, q, p ? c(0xffffff) : c(0xa8a8a8), p ? c(0xffffff) : c(0xc8c8c8), p ? c(0xc0c0c0) : c(0x6c6c6c), 14) }
    else { bevel(x, q, p ? c(0xfff3df) : c(0xe2703a), p ? c(0xffffff) : c(0xffa468), p ? c(0xd8b993) : c(0x9c3f1c), 14) } } } }
let all: [(String, (CGContext)->Void)] = [("AppIcon", { icon($0, .light) }), ("AppIcon-Dark", { icon($0, .dark) }), ("AppIcon-Tinted", { icon($0, .tinted) })]
func save(_ i: CGImage, _ n: String) { try! NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: n)) }
for (n, f) in all { save(image(1024, f), CommandLine.arguments[1] + "/" + n + ".png") }
