// Draws the demo organization's pictures: an avatar for each invented
// person (flat illustrations and a few Zulip-style identicons, never a
// photo of anyone) and the organization's icon. They are bundled with
// ZulipDemo, so this only needs running again to change them:
//
//     swift Scripts/screenshots/make-demo-avatars.swift Packages/ZulipKit/Sources/ZulipDemo/Pictures
//
// The drawing is deterministic: the same files come out every time.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 192.0

func color(_ hex: String) -> CGColor {
    var value: UInt64 = 0
    Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))).scanHexInt64(&value)
    return CGColor(
        srgbRed: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
        blue: Double(value & 0xFF) / 255, alpha: 1)
}

func canvas(_ side: Double, draw: (CGContext) -> Void) -> CGImage {
    let context = CGContext(
        data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Top-left origin, like the sketches these coordinates came from.
    context.translateBy(x: 0, y: side)
    context.scaleBy(x: 1, y: -1)
    draw(context)
    return context.makeImage()!
}

func write(_ image: CGImage, to url: URL) {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("could not write \(url.path)") }
}

// MARK: Illustrated people

enum Hair { case short, long, bun, curly, bald, sidePart, bob }

struct Face {
    var background: String
    var skin: String
    var hair: String
    var hairStyle: Hair
    var shirt: String
    var glasses = false
    var beard = false
}

func ellipse(_ context: CGContext, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ fill: String) {
    context.setFillColor(color(fill))
    context.fillEllipse(in: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h))
}

func drawFace(_ face: Face, in context: CGContext) {
    context.setFillColor(color(face.background))
    context.fill(CGRect(x: 0, y: 0, width: size, height: size))
    let cx = size / 2

    // Long hair falls behind the shoulders and head.
    if face.hairStyle == .long {
        context.setFillColor(color(face.hair))
        context.addPath(CGPath(
            roundedRect: CGRect(x: cx - 52, y: 44, width: 104, height: 118),
            cornerWidth: 44, cornerHeight: 44, transform: nil))
        context.fillPath()
    }
    if face.hairStyle == .bob {
        context.setFillColor(color(face.hair))
        context.addPath(CGPath(
            roundedRect: CGRect(x: cx - 50, y: 40, width: 100, height: 92),
            cornerWidth: 40, cornerHeight: 40, transform: nil))
        context.fillPath()
    }

    // Shoulders and neck.
    ellipse(context, cx, size + 26, 170, 150, face.shirt)
    context.setFillColor(color(face.skin))
    context.fill(CGRect(x: cx - 16, y: 112, width: 32, height: 34))
    context.setFillColor(color("#000000").copy(alpha: 0.12)!)
    context.fill(CGRect(x: cx - 16, y: 112, width: 32, height: 12))

    // Ears and head.
    ellipse(context, cx - 37, 88, 16, 22, face.skin)
    ellipse(context, cx + 37, 88, 16, 22, face.skin)
    ellipse(context, cx, 84, 74, 88, face.skin)

    if face.beard {
        context.setFillColor(color(face.hair))
        context.move(to: CGPoint(x: cx - 36, y: 86))
        context.addCurve(
            to: CGPoint(x: cx + 36, y: 86),
            control1: CGPoint(x: cx - 34, y: 146), control2: CGPoint(x: cx + 34, y: 146))
        context.addLine(to: CGPoint(x: cx + 26, y: 92))
        context.addCurve(
            to: CGPoint(x: cx - 26, y: 92),
            control1: CGPoint(x: cx + 18, y: 118), control2: CGPoint(x: cx - 18, y: 118))
        context.closePath()
        context.fillPath()
    }

    // Hair on top.
    context.setFillColor(color(face.hair))
    switch face.hairStyle {
    case .bald:
        break
    case .short, .long, .bob:
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: size, height: 70))
        context.fillEllipse(in: CGRect(x: cx - 41, y: 34, width: 82, height: 80))
        context.restoreGState()
        if face.hairStyle != .short {
            ellipse(context, cx - 34, 80, 14, 40, face.hair)
            ellipse(context, cx + 34, 80, 14, 40, face.hair)
        }
    case .sidePart:
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: size, height: 66))
        context.fillEllipse(in: CGRect(x: cx - 41, y: 34, width: 82, height: 80))
        context.restoreGState()
        context.move(to: CGPoint(x: cx - 40, y: 62))
        context.addCurve(
            to: CGPoint(x: cx + 40, y: 72),
            control1: CGPoint(x: cx - 10, y: 40), control2: CGPoint(x: cx + 20, y: 60))
        context.addLine(to: CGPoint(x: cx + 40, y: 56))
        context.closePath()
        context.fillPath()
    case .bun:
        ellipse(context, cx, 32, 34, 30, face.hair)
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: size, height: 68))
        context.fillEllipse(in: CGRect(x: cx - 40, y: 36, width: 80, height: 76))
        context.restoreGState()
    case .curly:
        for (dx, dy) in [(-34.0, 64.0), (-26, 48), (-12, 40), (4, 37), (19, 41), (31, 50), (37, 64),
                         (-36, 80), (38, 80)] {
            ellipse(context, cx + dx, dy, 30, 30, face.hair)
        }
    }

    // Eyes, brows and a smile.
    ellipse(context, cx - 14, 88, 7, 9, "#2B2522")
    ellipse(context, cx + 14, 88, 7, 9, "#2B2522")
    context.setStrokeColor(color("#2B2522"))
    context.setLineCap(.round)
    context.setLineWidth(3.5)
    context.move(to: CGPoint(x: cx - 12, y: 107))
    context.addQuadCurve(to: CGPoint(x: cx + 12, y: 107), control: CGPoint(x: cx, y: 116))
    context.strokePath()
    context.setFillColor(color("#E8705A").copy(alpha: 0.25)!)
    context.fillEllipse(in: CGRect(x: cx - 30, y: 98, width: 12, height: 8))
    context.fillEllipse(in: CGRect(x: cx + 18, y: 98, width: 12, height: 8))

    if face.glasses {
        context.setStrokeColor(color("#2B2522"))
        context.setLineWidth(3)
        context.strokeEllipse(in: CGRect(x: cx - 26, y: 78, width: 22, height: 20))
        context.strokeEllipse(in: CGRect(x: cx + 4, y: 78, width: 22, height: 20))
        context.move(to: CGPoint(x: cx - 4, y: 87))
        context.addLine(to: CGPoint(x: cx + 4, y: 87))
        context.strokePath()
    }
}

// MARK: Identicons and the bot

/// A Zulip-style default avatar: a symmetric 5×5 pattern from a seed.
func drawIdenticon(seed: UInt64, foreground: String, in context: CGContext) {
    context.setFillColor(color("#F0F0F0"))
    context.fill(CGRect(x: 0, y: 0, width: size, height: size))
    var state = seed
    func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }
    let cell = size / 6
    let inset = cell / 2
    context.setFillColor(color(foreground))
    for row in 0..<5 {
        for column in 0..<3 where next() % 2 == 0 {
            for mirrored in Set([column, 4 - column]) {
                context.fill(CGRect(
                    x: inset + Double(mirrored) * cell, y: inset + Double(row) * cell,
                    width: cell, height: cell))
            }
        }
    }
}

func drawBot(in context: CGContext) {
    context.setFillColor(color("#4F8DE4"))
    context.fill(CGRect(x: 0, y: 0, width: size, height: size))
    let cx = size / 2
    context.setStrokeColor(color("#FFFFFF"))
    context.setLineWidth(6)
    context.setLineCap(.round)
    context.move(to: CGPoint(x: cx, y: 52))
    context.addLine(to: CGPoint(x: cx, y: 34))
    context.strokePath()
    ellipse(context, cx, 30, 16, 16, "#FFFFFF")
    context.setFillColor(color("#FFFFFF"))
    context.addPath(CGPath(
        roundedRect: CGRect(x: cx - 52, y: 52, width: 104, height: 84),
        cornerWidth: 22, cornerHeight: 22, transform: nil))
    context.fillPath()
    context.setFillColor(color("#4F8DE4"))
    context.addPath(CGPath(
        roundedRect: CGRect(x: cx - 34, y: 76, width: 22, height: 22),
        cornerWidth: 6, cornerHeight: 6, transform: nil))
    context.addPath(CGPath(
        roundedRect: CGRect(x: cx + 12, y: 76, width: 22, height: 22),
        cornerWidth: 6, cornerHeight: 6, transform: nil))
    context.fillPath()
    context.fill(CGRect(x: cx - 22, y: 112, width: 44, height: 7))
    context.setFillColor(color("#FFFFFF"))
    context.fill(CGRect(x: cx - 30, y: 136, width: 60, height: 16))
    ellipse(context, cx, size + 30, 150, 120, "#FFFFFF")
}

// MARK: The organization's icon

func drawRealmIcon(in context: CGContext, side: Double) {
    let gradient = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [color("#5AB0F0"), color("#2F6FD6")] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(
        gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: side), options: [])
    let unit = side / 256
    context.setFillColor(color("#FFFFFF"))
    // A cloud.
    for (x, y, d) in [(92.0, 116.0, 70.0), (132, 96, 86), (172, 120, 60)] {
        context.fillEllipse(in: CGRect(
            x: (x - d / 2) * unit, y: (y - d / 2) * unit, width: d * unit, height: d * unit))
    }
    context.addPath(CGPath(
        roundedRect: CGRect(x: 58 * unit, y: 116 * unit, width: 144 * unit, height: 34 * unit),
        cornerWidth: 17 * unit, cornerHeight: 17 * unit, transform: nil))
    context.fillPath()
    // Wind beneath it.
    context.setStrokeColor(color("#FFFFFF").copy(alpha: 0.9)!)
    context.setLineCap(.round)
    context.setLineWidth(12 * unit)
    for (x0, x1, y) in [(52.0, 170.0, 178.0), (84, 204, 206)] {
        context.move(to: CGPoint(x: x0 * unit, y: y * unit))
        context.addLine(to: CGPoint(x: (x1 - 16) * unit, y: y * unit))
        context.addArc(
            center: CGPoint(x: (x1 - 16) * unit, y: (y - 16) * unit), radius: 16 * unit,
            startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: true)
        context.strokePath()
    }
}

// MARK: Who looks like what

let faces: [Int: Face] = [
    1: Face(background: "#CFE3F7", skin: "#E0AC88", hair: "#4A3020", hairStyle: .sidePart, shirt: "#3B6EA8"),
    2: Face(background: "#F7D9C4", skin: "#F1C7A5", hair: "#A8A39D", hairStyle: .bob, shirt: "#2F7D6D", glasses: true),
    3: Face(background: "#D8EFD3", skin: "#C68863", hair: "#2B2522", hairStyle: .short, shirt: "#C7553B", beard: true),
    4: Face(background: "#E6DDF7", skin: "#F6D5BC", hair: "#2B2522", hairStyle: .bun, shirt: "#5B5FC7"),
    5: Face(background: "#FBE7B5", skin: "#7A4A32", hair: "#2B2522", hairStyle: .bald, shirt: "#2E8B57", glasses: true),
    6: Face(background: "#D3ECEF", skin: "#F1C7A5", hair: "#D9B061", hairStyle: .long, shirt: "#8E5BB5"),
    7: Face(background: "#F9D3DE", skin: "#A0694A", hair: "#2B2522", hairStyle: .long, shirt: "#E08A2E"),
    8: Face(background: "#DCE8D0", skin: "#E0AC88", hair: "#8E3B1F", hairStyle: .short, shirt: "#4E6E3A", beard: true),
    9: Face(background: "#F3E1C8", skin: "#5C3A27", hair: "#2B2522", hairStyle: .curly, shirt: "#C2416B"),
    10: Face(background: "#D6E4F5", skin: "#F6D5BC", hair: "#6B4428", hairStyle: .bob, shirt: "#D4A017"),
    12: Face(background: "#EFE3D3", skin: "#F1C7A5", hair: "#2B2522", hairStyle: .bob, shirt: "#3A8FB7", glasses: true),
]
let identicons: [Int: (UInt64, String)] = [
    11: (0x5EED_0111, "#B5651D"),
    13: (0x5EED_0213, "#2E9C8A"),
]

let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Pictures", isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for (id, face) in faces {
    write(canvas(size) { drawFace(face, in: $0) }, to: output.appendingPathComponent("avatar-\(id).png"))
}
for (id, identicon) in identicons {
    write(
        canvas(size) { drawIdenticon(seed: identicon.0, foreground: identicon.1, in: $0) },
        to: output.appendingPathComponent("avatar-\(id).png"))
}
write(canvas(size) { drawBot(in: $0) }, to: output.appendingPathComponent("avatar-14.png"))
write(canvas(256) { drawRealmIcon(in: $0, side: 256) }, to: output.appendingPathComponent("realm-icon.png"))
print("Wrote \(faces.count + identicons.count + 1) avatars and the realm icon to \(output.path)")
