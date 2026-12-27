import CoreGraphics
let d = CGMainDisplayID()
let o = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
let m = (CGDisplayCopyAllDisplayModes(d, o) as! [CGDisplayMode])
print("MODES", CGDisplayBounds(d), Set(m.map { "\($0.width)x\($0.height)" }).sorted())
if CommandLine.arguments.count > 1, let w = m.filter({ $0.width >= 1280 && $0.height >= 800 }).min(by: { $0.width < $1.width }) {
  var c: CGDisplayConfigRef?
  CGBeginDisplayConfiguration(&c); CGConfigureDisplayWithDisplayMode(c, d, w, nil)
  print("SET", CGCompleteDisplayConfiguration(c, .permanently).rawValue, CGDisplayBounds(d))
}
