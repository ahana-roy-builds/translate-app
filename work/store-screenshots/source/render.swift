import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

typealias F = CGFloat
let W: F = 1320
let H: F = 2868
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
var c: CGContext!
let here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
func file(_ s: String) -> URL { here.appendingPathComponent(s) }
func image(_ s: String) -> CGImage {
  CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(file(s) as CFURL, nil)!, 0, nil)!
}
func save(_ img: CGImage, _ path: String, _ q: F = 0.965) {
  let d = CGImageDestinationCreateWithURL(
    file(path) as CFURL,
    path.hasSuffix(".png") ? UTType.png.identifier as CFString : UTType.jpeg.identifier as CFString,
    1, nil)!
  CGImageDestinationAddImage(
    d, img, [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary)
  precondition(CGImageDestinationFinalize(d))
}
func frame(_ w: F, _ h: F, _ body: () -> Void) -> CGImage {
  let old = c
  c = CGContext(
    data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
  c.translateBy(x: 0, y: h)
  c.scaleBy(x: 1, y: -1)
  c.interpolationQuality = .high
  body()
  let img = c.makeImage()!
  c = old
  return img
}
func point(_ x: F, _ y: F) -> CGPoint { CGPoint(x: x, y: y) }
func rect(_ x: F, _ y: F, _ w: F, _ h: F) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
func group(_ body: () -> Void) {
  c.saveGState()
  body()
  c.restoreGState()
}
func col(_ code: String, _ a: F = 1) -> CGColor {
  let v = Int(code, radix: 16)!
  return CGColor(
    colorSpace: rgb, components: [F(v >> 16) / 255, F(v >> 8 & 255) / 255, F(v & 255) / 255, a])!
}
func path(_ r: CGRect, _ radius: F) -> CGPath {
  CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}
func box(_ r: CGRect, _ radius: F, _ code: String, _ a: F = 1) {
  c.setFillColor(col(code, a))
  c.addPath(path(r, radius))
  c.fillPath()
}
func stroke(_ p: CGPath, _ w: F, _ code: String, _ a: F = 1) {
  c.setLineCap(.round)
  c.setLineJoin(.round)
  c.setLineWidth(w)
  c.setStrokeColor(col(code, a))
  c.addPath(p)
  c.strokePath()
}
func clip(_ r: CGRect, _ radius: F) {
  c.addPath(path(r, radius))
  c.clip()
}
func shade(_ colors: [String], _ start: CGPoint, _ end: CGPoint, _ alpha: F = 1) {
  let gradient = CGGradient(
    colorsSpace: rgb, colors: colors.map { col($0, alpha) } as CFArray, locations: nil)!
  c.drawLinearGradient(
    gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
func aura(_ x: F, _ y: F, _ r: F, _ code: String, _ a: F, _ f: F = 1) {
  group {
    c.translateBy(x: x, y: y)
    c.scaleBy(x: 1, y: f)
    let g = CGGradient(
      colorsSpace: rgb, colors: [col(code, a), col(code, a * 0.49), col(code, 0)] as CFArray,
      locations: [0, 0.45, 1])!
    c.drawRadialGradient(
      g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: r, options: [])
  }
}
func draw(_ img: CGImage, _ r: CGRect) {
  group {
    c.translateBy(x: r.minX, y: r.maxY)
    c.scaleBy(x: 1, y: -1)
    c.draw(img, in: rect(0, 0, r.width, r.height))
  }
}
func shadow(_ color: String = "08102D", _ a: F = 0.24, _ dy: F = 38, _ blur: F = 58) {
  c.setShadow(offset: CGSize(width: 0, height: -dy), blur: blur, color: col(color, a))
}
let faces = ["manrope", "fraunces", "figtree"].map {
  CTFontCreateWithGraphicsFont(
    CGFont(CGDataProvider(url: file("source/fonts/" + $0 + ".ttf") as CFURL)!)!, 100, nil, nil)
}
func font(_ ty: Int, _ size: F, _ weight: F) -> CTFont {
  let desc = CTFontDescriptorCreateWithAttributes(
    [kCTFontVariationAttribute: [2_003_265_652: weight, 1_869_640_570: 72]] as CFDictionary)
  return CTFontCreateCopyWithAttributes(faces[ty], size, nil, desc)
}
let white = "FFFFFF"
func line(_ s: String, _ ty: Int, _ size: F, _ weight: F, _ color: String, _ track: F) -> CTLine {
  let a: [NSAttributedString.Key: Any] = [
    .init(kCTFontAttributeName as String): font(ty, size, weight),
    .init(kCTForegroundColorAttributeName as String): col(color),
    .init(kCTKernAttributeName as String): size * track,
  ]
  return CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: a))
}
func width(_ l: CTLine) -> F { CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)) }
@discardableResult func text(
  _ s: String, _ x: F, _ baseline: F, _ size: F, _ ty: Int = 0, _ weight: F = 800,
  _ color: String = white, _ limit: F = 1170, _ track: F = -0.045, _ centered: Bool = true,
  _ grad: [String] = []
) -> F {
  let a = line(s, ty, size, weight, color, track)
  let scale = min(1, limit / width(a))
  let w = width(a) * scale
  let left = centered ? x - w / 2 : x
  group {
    c.translateBy(x: left, y: baseline)
    c.scaleBy(x: scale, y: -scale)
    c.textMatrix = .identity
    c.textPosition = .zero
    if !grad.isEmpty { c.setTextDrawingMode(.clip) }
    CTLineDraw(a, c)
    if !grad.isEmpty { shade(grad, .zero, point(w / scale, 0)) }
  }
  return w
}
func screen(_ name: String) -> CGImage { image("source/screens/" + name + ".png") }
// The complete frame, side buttons and bottom bezel must sit inside the canvas.
func phone(_ name: String, _ cx: F, _ y: F, _ w: F) {
  let img = screen(name)
  let h = w * F(img.height) / F(img.width)
  precondition(
    cx - w * 0.536 > 30 && cx + w * 0.536 < W - 30 && y - w * 0.030 > 45
      && y + h + w * 0.030 < H - 60, "Phone clipped: " + name)
  group {
    c.translateBy(x: cx - w / 2, y: y)
    c.scaleBy(x: w / 1000, y: w / 1000)
    let ht = 1000 * F(img.height) / F(img.width)
    let display = rect(0, 0, 1000, ht)
    let rim = F(29)
    let out = display.insetBy(dx: -rim, dy: -rim)
    group {
      shadow("082252", 0.24, 33, 60)
      box(out, 138 + rim, "12121A")
    }
    for (sy, l) in [(397, 82), (573, 158), (770, 158), (611, 248)] {
      let x: F = sy == 611 ? 1024 : -35
      group {
        clip(rect(x, F(sy), 11, F(l)), 4)
        shade(["0F1319", "8491A1", "C8D2DD", "6E7582", "17161C"], point(x, 0), point(x + 11, 0))
      }
    }
    group {
      clip(out, 138 + rim)
      shade(
        ["2B3447", "C7D1E5", "5A6677", "D2DAE3", "191B25", "A4ADBB", "565D66", "DCE3F1", "22253B"],
        point(-20, 0), point(1040, 150))
    }
    stroke(path(out, 138 + rim), 2, "1D2030")
    stroke(path(out.insetBy(dx: 4, dy: 4), 134 + rim), 2, "FFFFFF", 0.76)
    box(display.insetBy(dx: -20, dy: -20), 158, "090A0E")
    stroke(path(display.insetBy(dx: -18, dy: -18), 156), 2, "2F3035")
    group {
      clip(display, 138)
      draw(img, display)
    }
    box(rect(357, 27, 286, 85), 42.5, "050508")
    box(rect(581, 53, 33, 33), 16.5, "11111B")
    box(rect(585, 56, 25, 25), 12.5, "0B0A16")
    aura(592, 63, 11, "222C56", 0.85)
  }
}
func waves(_ idx: Int, _ theme: Int) {
  let factor = idx % 2 == 0 ? F(1) : F(-1)
  group {
    if factor < 0 {
      c.translateBy(x: W, y: 0)
      c.scaleBy(x: -1, y: 1)
    }
    for j in 0..<3 {
      let p = CGMutablePath()
      let base: F = [1040, 1810, 2180][j] + F((idx + 1) % 3) * 50
      p.move(to: point(-500, base + 490))
      p.addCurve(
        to: point(1750, base - 265), control1: point(90, base - 1150),
        control2: point(1000, base + 1190))
      p.addCurve(
        to: point(-500, base + 880), control1: point(1130, base + 1790),
        control2: point(350, base - 490))
      p.closeSubpath()
      group {
        c.addPath(p)
        c.clip()
        let palette =
          theme == 0
          ? [
            ["69FFEA", "448DFF", "8F48F8"], ["8BE2FF", "2A5AE4", "C93AF5"],
            ["B369FF", "345BFA", "14E5DF"],
          ]
          : [
            ["ACF7FF", "568BFF", "74FFE3"], ["4B73F5", "8A5BFF", "B3E9FF"],
            ["39E3FC", "7EABFF", "7CF7C4"],
          ]
        shade(palette[j], point(0, base - 210), point(W, base + 160))
        aura(0, base + 320, 620, palette[j][2], 0.85)
      }
      stroke(p, 2, white, 0.34)
    }
  }
}
let ids = ["postcards", "wave", "atlas"]
let titles = ["Postcards", "Wave", "Atlas"]
let screens = [
  "trip-listen-0", "trip-listen-1", "trip-listen-2", "trip-listen-3", "trip-listen-4", "guest",
  "trip-history", "trip-packs",
]
let stories = [
  ["Which", "platform?", "Translate between English and Spanish"],
  ["One bowl of", "ramen, please", "Order in Japanese"],
  ["Which way to", "the café?", "Ask for directions in French"],
  ["Can I check", "in now?", "Ask in Italian"],
]
let plain = [
  ["Find your", "platform", "Translate between English and Spanish"],
  ["Order ramen", "in Japanese", "Hear the reply in English"],
  ["Ask for", "directions", "Find the café with a little help in French"],
  ["Check in", "at your hotel", "Translate between English and Italian"],
]
let voyage = [
  ["Catch a train", "to Madrid", "English to Spanish and back"],
  ["Order ramen", "in Kyoto", "English and Japanese"],
  ["Find a café", "in Paris", "English and French"],
  ["Check in", "by the sea", "English and Italian"],
]
let features = [
  ["Talk", "face to face", "Read from opposite ends of one iPhone"],
  ["Pair two", "iPhones", "See the conversation on both screens"],
  ["Resume from", "History", "Tap a saved chat to continue"],
  ["Translate", "offline", "Download your languages before you go"],
]
let content = [stories + features, plain + features, voyage + features]
let paper = ["FFEEC7", "FFD8D4", "D8F4EB", "FFE3CB", "DAEEFA", "FFECD4", "E2F1DA", "EEDCF1"]
let accent = ["AE391F", "AA303B", "086259", "994122", "175299", "923714", "08605B", "63417F"]
// Tile boundaries in the three original illustration sheets, excluding the seams.
func landscape(_ i: Int) -> CGImage {
  if i < 4 {
    let full = image("source/scenes.png")
    let size = F(full.width) / 2
    return full.cropping(to: rect(F(i % 2) * size + 2, F(i / 2) * size + 2, size - 4, size - 4))!
  }
  let idx = [4, 6, 3, 7][i - 4]
  let art = image(idx < 6 ? "source/prints.png" : "source/travel.png")
  let edges: [F] = [2, 543, 1035, 1534]
  let row = idx / 2
  let tile =
    idx < 6
    ? rect(idx % 2 == 0 ? 3 : 515, edges[row], 506, edges[row + 1] - edges[row] - 5)
    : rect(idx % 2 == 0 ? 3 : 890, 3, 881, 881)
  return art.cropping(to: tile)!
}
func scene(_ i: Int, _ dy: F, _ height: F) {
  let art = landscape(i)
  let start: F = max(0, dy)
  draw(art, rect(0, dy, W, height))
  if start > 0 {
    let a = CGGradient(
      colorsSpace: rgb, colors: [col(paper[i]), col(paper[i], 0)] as CFArray, locations: nil)!
    group {
      c.clip(to: rect(0, 0, W, start + 130))
      c.drawLinearGradient(
        a, start: point(0, start), end: point(0, start + 127), options: .drawsBeforeStartLocation)
    }
  }
}
func waveform(_ x: F, _ y: F, _ color: String, _ other: String) {
  for k in -12...12 {
    let l: F = 14 + F(81) * pow(abs(sin(F(k) * 0.74 + 1.50)), 1.85) * exp(-abs(F(k)) * 0.13)
    box(rect(x + F(k) * 20 - 6, y - l / 2, 12, l), 6, k < 0 ? color : other)
  }
}
func layout(_ j: Int, _ i: Int, _ name: String) {
  if i == 5 {
    let center: F = [1160, 898, 1100][j]
    let w: F = 561
    let cx: F = 344
    precondition(W - 2 * cx - w * 1.072 > 26)
    phone("guest", cx, center, w)
    phone("host", W - cx, center, w)
    let base = center + w * 2.21
    let ink = j == 0 ? "162938" : white
    let color = j == 0 ? accent[i] : "BCFFF0"
    text("English", cx, base + 104, 63, 2, 720, ink, 500, -0.022)
    text("Spanish", W - cx, base + 104, 63, 2, 720, ink, 500, -0.022)
    text(
      "Only the host needs a Pro subscription", 660, base + 274, 52, 2, 610,
      j == 0 ? "162938" : white, 1172, -0.015)
    if j == 1 {
      waveform(660, 715, color, white)
      waveform(660, 2618, white, color)
    }
  } else {
    let py: F = [954, 704, 873][j]
    let w: F = [817, 928, 852][j] - (i == 0 ? 17 : 0)
    phone(name, 660, py, w)
    if i == 0 {
      text(
        "Unlimited translation requires a Pro subscription", 660, 2811, 42, 2, 670,
        j == 0 ? "382926" : "101A50", 1172, -0.01)
    }
  }
}
func renderWave(_ i: Int, _ img: String, _ t: [String]) {
  let a = ["3034C6", "253ECB", "342392", "174ABC", "4234D7", "1937C3", "3F22AC", "293AC3"][i]
  shade([a, "4A65FB", i == 5 ? "2B299F" : "73CFFF"], point(610, 0), point(980, 2850))
  aura(120, 890, 840, "0468FF", 0.85)
  aura(1190, 1190, 1460, "AF51FF", 0.72)
  waves(i, i % 2)
  if i == 5 {
    let gr = CGGradient(
      colorsSpace: rgb, colors: [col("2C2EA7", 0), col("242BA1", 0.94)] as CFArray, locations: nil)!
    c.drawLinearGradient(
      gr, start: point(660, 1850), end: point(660, 2240), options: .drawsAfterEndLocation)
  }
  text(t[0], 660, 233, 161, 0, 800, white, 1170, -0.035)
  text(t[1], 660, 413, 161, 0, 800, "9AFFE6", 1170, -0.035)
  text(t[2], 660, 539, 54, 2, 580, white, 1160, -0.018)
  layout(1, i, img)
}
func renderPrint(_ i: Int, _ img: String, _ t: [String]) {
  box(rect(0, 0, W, H), 0, paper[i])
  let rise: [F] = [-67, 142, 300, 409, 152, 34, 35, 10]
  let heights: [F] = [1344, 1296, 1164, 1070, 1296, 1230, 1290, 1390]
  scene(i, rise[i], heights[i])
  text(t[0], 660, 195, 150, 1, 625, "142D42", 1160, -0.025)
  text(t[1], 660, 349, 156, 1, 660, accent[i], 1135, -0.024)
  text(t[2], 660, 461, 52, 2, 615, "173347", 1090, -0.014)
  layout(0, i, img)
}
func renderAtlas(_ i: Int, _ img: String, _ t: [String]) {
  shade(["272A99", "515EF8", "68C2FD"], point(410, 690), point(950, 2980))
  aura(1260, 1600, 1330, "A743FE", 0.71)
  let dy: [F] = [14, 131, 306, 398, 116, 4, 27, 0]
  let heights: [F] = [1180, 1250, 1090, 972, 1230, 1270, 1180, 1270]
  group {
    let p = CGMutablePath()
    p.move(to: point(0, 0))
    p.addLine(to: point(W, 0))
    p.addLine(to: point(W, 1050))
    p.addCurve(to: point(0, 1070), control1: point(965, 1370), control2: point(448, 850))
    p.closeSubpath()
    c.addPath(p)
    c.clip()
    box(rect(0, 0, W, H), 0, paper[i])
    scene(i, dy[i], heights[i])
  }
  group {
    c.translateBy(x: 0, y: 133)
    waves(i + 1, 1)
  }
  if i == 5 {
    let gr = CGGradient(
      colorsSpace: rgb, colors: [col("2C2EA7", 0), col("232692", 0.9)] as CFArray, locations: nil)!
    c.drawLinearGradient(
      gr, start: point(660, 2010), end: point(660, 2440), options: .drawsAfterEndLocation)
  }
  text(t[0], 660, 197, 149, 0, 800, "0B1B4D", 1170, -0.041)
  text(t[1], 660, 359, 151, 0, 800, "3536CE", 1160, -0.039, true, ["0A49C8", "5330C7"])
  text(t[2], 660, 461, 52, 2, 650, "132054", 1100, -0.013)
  layout(2, i, img)
}
func render(_ j: Int, _ i: Int) {
  let base = ids[j] + "-0" + String(i + 1)
  let main = frame(W, H) {
    [renderPrint, renderWave, renderAtlas][j](i, screens[i], content[j][i])
  }
  save(main, "gallery/dist/full/" + base + ".jpg", 0.966)
  save(main, "build/masters/" + base + ".png")
  for (w, dir) in [(528, "gallery/dist/thumb/"), (253, "build/previews/")] {
    let h = (F(w) * H / W).rounded()
    let temp = frame(F(w), h) { draw(main, rect(0, 0, F(w), h)) }
    save(temp, dir + base + ".jpg", 0.91)
  }
  print(base)
}
let run = CommandLine.arguments.dropFirst().map { String($0) }
let manifest = ids.indices.map { j -> [String: Any] in
  ["id": ids[j], "name": titles[j], "items": content[j].map { [$0[0] + " " + $0[1], $0[2]] }]
}
try! JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]).write(
  to: file("gallery/dist/sets.json"))
for j in ids.indices {
  for i in 0..<8
  where run.isEmpty || run.contains(ids[j]) || run.contains(ids[j] + "-0" + String(i + 1)) {
    autoreleasepool { render(j, i) }
  }
}
