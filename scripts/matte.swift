// Recovers true alpha from two renders of the same image: one over white, one over black.
// alpha = 1 - (white - black); the render over black is exactly the premultiplied color.
// Usage: swift scripts/matte.swift <on-white.png> <on-black.png> <out.png>
import AppKit

let a = CommandLine.arguments
func load(_ p: String) -> NSBitmapImageRep {
    let src = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: p)))!
    // Normalise to 8-bit premultiplied RGBA (the only bitmap format AppKit can draw into).
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: src.pixelsWide, pixelsHigh: src.pixelsHigh,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bitmapFormat: [],
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    src.draw(in: NSRect(x: 0, y: 0, width: src.pixelsWide, height: src.pixelsHigh))
    NSGraphicsContext.restoreGraphicsState()
    return rep
}
let w = load(a[1]), b = load(a[2])
let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w.pixelsWide, pixelsHigh: w.pixelsHigh,
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bitmapFormat: [],
                           bytesPerRow: 0, bitsPerPixel: 0)!
let pw = w.bitmapData!, pb = b.bitmapData!, po = out.bitmapData!
for i in stride(from: 0, to: w.bytesPerRow * w.pixelsHigh, by: 4) {
    let diff = (Int(pw[i]) - Int(pb[i]) + Int(pw[i+1]) - Int(pb[i+1]) + Int(pw[i+2]) - Int(pb[i+2])) / 3
    let alpha = max(0, min(255, 255 - diff))
    for c in 0..<3 { po[i+c] = UInt8(min(Int(pb[i+c]), alpha)) }
    po[i+3] = UInt8(alpha)
}
try! out.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[3]))
