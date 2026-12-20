import AppKit
import Foundation

// 按既定控制端方向由品牌 SVG 生成 Windows 的多尺寸图标。
let logo = NSImage(contentsOfFile: "Assets/AppIcon/I1-host.svg")!
let sizes = [16, 24, 32, 48, 64]
var icon = Data([0,0,1,0,UInt8(sizes.count),0])
var payload = Data()
func append32(_ number: Int) {
    var value = UInt32(number).littleEndian
    withUnsafeBytes(of: &value) { icon.append(contentsOf: $0) }
}
for n in sizes {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.translateBy(x: CGFloat(n), y: 0)
    context.cgContext.scaleBy(x: -1, y: 1)
    logo.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
    NSGraphicsContext.restoreGraphicsState()
    let bytes = rep.representation(using: .png, properties: [:])!
    icon.append(contentsOf: [UInt8(n),UInt8(n),0,0,1,0,32,0])
    append32(bytes.count)
    append32(6 + 16 * sizes.count + payload.count)
    payload.append(bytes)
}
icon.append(payload)
try icon.write(to: URL(fileURLWithPath: "Assets/AppIcon/Controller.ico"), options: .atomic)
