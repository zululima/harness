// Draws Harness's app icon, the ring of a harness with its three straps, and writes every size
// of the AppIcon set. Run from anywhere: swift src/apple/scripts/draw-icon.swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let iconSet = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../Harness/Assets.xcassets/AppIcon.appiconset").standardizedFileURL

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGColor {
    CGColor(colorSpace: space, components: [red / 255, green / 255, blue / 255, 1])!
}
let nightTop = color(44, 56, 92)
let nightBottom = color(17, 22, 40)
let strap = color(236, 232, 222)
let ring = color(240, 138, 62)

/// Everything is drawn on a 1024 point canvas with the origin at the bottom left.
func drawArt(in context: CGContext) {
    let gradient = CGGradient(colorsSpace: space, colors: [nightBottom, nightTop] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 0), end: CGPoint(x: 512, y: 1024), options: [])

    let centre = CGPoint(x: 512, y: 540)
    context.setStrokeColor(strap)
    context.setLineWidth(92)
    context.setLineCap(.butt)
    for end in [CGPoint(x: 80, y: 1010), CGPoint(x: 944, y: 1010), CGPoint(x: 512, y: -40)] {
        context.move(to: centre)
        context.addLine(to: end)
    }
    context.strokePath()

    // The ring covers where the straps meet.
    context.setFillColor(nightBottom)
    context.fillEllipse(in: CGRect(x: centre.x - 150, y: centre.y - 150, width: 300, height: 300))
    context.setStrokeColor(ring)
    context.setLineWidth(64)
    context.strokeEllipse(in: CGRect(x: centre.x - 150, y: centre.y - 150, width: 300, height: 300))
}

func render(pixels: Int, mac: Bool) -> CGImage {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    if mac {
        // A Mac icon is a rounded square inside the canvas; an iPhone icon fills it and iOS cuts the corners.
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        context.addPath(CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil))
        context.clip()
        context.translateBy(x: 100, y: 100)
        context.scaleBy(x: 824.0 / 1024, y: 824.0 / 1024)
    }
    drawArt(in: context)
    return context.makeImage()!
}

func write(_ image: CGImage, _ name: String) {
    let destination = CGImageDestinationCreateWithURL(
        iconSet.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
}

var images: [[String: String]] = [
    ["filename": "icon-ios-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"]
]
write(render(pixels: 1024, mac: false), "icon-ios-1024.png")
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon-mac-\(points)@\(scale)x.png"
        write(render(pixels: points * scale, mac: true), name)
        images.append(["filename": name, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)"])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let data = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try data.write(to: iconSet.appendingPathComponent("Contents.json"))
