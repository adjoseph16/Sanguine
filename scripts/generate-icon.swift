// Regenerate with: xcrun swift -module-cache-path /private/tmp/sanguine-swift-cache scripts/generate-icon.swift
import CoreGraphics
import ImageIO
import Foundation

let size = 1024
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
    bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let burgundy = CGColor(red: 0.56, green: 0.16, blue: 0.24, alpha: 1)
context.setFillColor(burgundy)
context.fill(CGRect(x: 0, y: 0, width: size, height: size))
context.move(to: CGPoint(x: 512, y: 820))
context.addCurve(to: CGPoint(x: 285, y: 410), control1: CGPoint(x: 470, y: 740), control2: CGPoint(x: 285, y: 550))
context.addCurve(to: CGPoint(x: 512, y: 190), control1: CGPoint(x: 285, y: 278), control2: CGPoint(x: 380, y: 190))
context.addCurve(to: CGPoint(x: 739, y: 410), control1: CGPoint(x: 644, y: 190), control2: CGPoint(x: 739, y: 278))
context.addCurve(to: CGPoint(x: 512, y: 820), control1: CGPoint(x: 739, y: 550), control2: CGPoint(x: 554, y: 740))
context.closePath()
context.setFillColor(CGColor(gray: 1, alpha: 1))
context.fillPath()
context.move(to: CGPoint(x: 348, y: 426))
for point in [CGPoint(x: 423, y: 426), CGPoint(x: 470, y: 515), CGPoint(x: 525, y: 334), CGPoint(x: 577, y: 426), CGPoint(x: 676, y: 426)] { context.addLine(to: point) }
context.setLineWidth(23)
context.setLineCap(.round)
context.setLineJoin(.round)
context.setStrokeColor(burgundy)
context.strokePath()
let destination = URL(fileURLWithPath: "Sanguine/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
let writer = CGImageDestinationCreateWithURL(destination as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(writer, context.makeImage()!, nil)
precondition(CGImageDestinationFinalize(writer))
