import CoreGraphics
import Foundation
import ImageIO

let fm = FileManager.default
let sortedFiles = try! fm.contentsOfDirectory(atPath: "gallery/dist/full").sorted()
let expected = ["atlas", "postcards", "wave"].flatMap { name in
  (1...8).map { name + "-0" + String($0) + ".jpg" }
}
precondition(sortedFiles == expected, "Check the image names and set sizes")
for file in sortedFiles {
  autoreleasepool {
    let stem = String(file.dropLast(4))
    for (fn, w, h) in [
      ("gallery/dist/full/" + file, 1320, 2868), ("build/masters/" + stem + ".png", 1320, 2868),
      ("gallery/dist/thumb/" + file, 528, 1147),
    ] {
      let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: fn) as CFURL, nil)!
      let image = CGImageSourceCreateImageAtIndex(
        src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)!
      precondition(image.width == w && image.height == h, fn)
      precondition(image.colorSpace?.model == .rgb && image.bitsPerComponent == 8, fn)
      precondition(
        [CGImageAlphaInfo.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo), fn)
      precondition(CGImageSourceGetStatus(src) == .statusComplete, fn)
    }
  }
}
print(
  "24 JPG files, 24 PNG masters, 24 previews. Full resolution 1320 × 2868, 8-bit RGB, no alpha. All images decoded."
)
