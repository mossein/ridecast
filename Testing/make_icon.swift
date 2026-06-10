import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let cs = CGColorSpaceCreateDeviceRGB()

// Opaque context (noneSkipLast → no alpha channel in the saved PNG)
let ctx = CGContext(
    data: nil,
    width: size, height: size,
    bitsPerComponent: 8, bytesPerRow: 0,
    space: cs,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
)!

let w = CGFloat(size)

// MARK: - Background: calming midnight → teal gradient
let grad = CGGradient(
    colorsSpace: cs,
    colors: [
        CGColor(red: 0.09, green: 0.10, blue: 0.24, alpha: 1),
        CGColor(red: 0.16, green: 0.28, blue: 0.42, alpha: 1),
        CGColor(red: 0.20, green: 0.45, blue: 0.48, alpha: 1)
    ] as CFArray,
    locations: [0, 0.55, 1]
)!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: w), end: CGPoint(x: w, y: 0), options: [])

let c = w / 2

// MARK: - Concentric ripples (sonar ping from a place)
for (i, r) in [150.0, 270.0, 390.0].enumerated() {
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85 - Double(i) * 0.24))
    ctx.setLineWidth(40 - Double(i) * 7)
    ctx.strokeEllipse(in: CGRect(x: c - r, y: c - r, width: r * 2, height: r * 2))
}

// MARK: - Origin dot (the "place")
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
ctx.fillEllipse(in: CGRect(x: c - 58, y: c - 58, width: 116, height: 116))

let image = ctx.makeImage()!
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let url = URL(fileURLWithPath: out) as CFURL
let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
CGImageDestinationFinalize(dest)
print("wrote \(out)")
