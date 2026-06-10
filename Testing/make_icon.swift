import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let cs = CGColorSpaceCreateDeviceRGB()

// Opaque context (noneSkipLast → no alpha channel in the saved PNG; App Store requires this)
let ctx = CGContext(
    data: nil,
    width: size, height: size,
    bitsPerComponent: 8, bytesPerRow: 0,
    space: cs,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
)!

let w = CGFloat(size)
let c = w / 2

// Twilight violet — matches Theme.accent (#8B7CF6).
func amber(_ a: CGFloat) -> CGColor { CGColor(red: 0.545, green: 0.486, blue: 0.965, alpha: a) }

// MARK: - Background: deep cool slate, a touch lifted toward the centre (lamplight pooling)
let bg = CGGradient(
    colorsSpace: cs,
    colors: [
        CGColor(red: 0.102, green: 0.114, blue: 0.169, alpha: 1),  // #1A1D2B
        CGColor(red: 0.043, green: 0.051, blue: 0.078, alpha: 1)   // #0B0D14
    ] as CFArray,
    locations: [0, 1]
)!
ctx.drawRadialGradient(
    bg,
    startCenter: CGPoint(x: c, y: c), startRadius: 0,
    endCenter: CGPoint(x: c, y: c), endRadius: w * 0.72,
    options: [.drawsAfterEndLocation]
)

// MARK: - Concentric ripples (a place pinging into the dark), each with an amber glow halo
let ripples: [(r: CGFloat, alpha: CGFloat, width: CGFloat)] = [
    (150, 0.95, 40),
    (270, 0.60, 33),
    (390, 0.32, 26)
]
for ring in ripples {
    let rect = CGRect(x: c - ring.r, y: c - ring.r, width: ring.r * 2, height: ring.r * 2)
    // Wide, faint glow pass underneath.
    ctx.setStrokeColor(amber(ring.alpha * 0.30))
    ctx.setLineWidth(ring.width * 2.4)
    ctx.strokeEllipse(in: rect)
    // Crisp pass on top.
    ctx.setStrokeColor(amber(ring.alpha))
    ctx.setLineWidth(ring.width)
    ctx.strokeEllipse(in: rect)
}

// MARK: - Origin dot (the "place") with a soft radial glow
let glow = CGGradient(
    colorsSpace: cs,
    colors: [amber(0.55), amber(0)] as CFArray,
    locations: [0, 1]
)!
ctx.drawRadialGradient(
    glow,
    startCenter: CGPoint(x: c, y: c), startRadius: 0,
    endCenter: CGPoint(x: c, y: c), endRadius: 150,
    options: []
)
ctx.setFillColor(amber(1))
ctx.fillEllipse(in: CGRect(x: c - 64, y: c - 64, width: 128, height: 128))

let image = ctx.makeImage()!
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let url = URL(fileURLWithPath: out) as CFURL
let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
CGImageDestinationFinalize(dest)
print("wrote \(out)")
