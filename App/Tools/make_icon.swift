import AppKit
import CoreGraphics

// Draws the app icon: a white shield holding a chat bubble with a small lock.
// variant: "light", "dark", "tinted"
let args = CommandLine.arguments
let variant = args[1]
let out = args[2]
let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: variant == "tinted" ? CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)! : cs,
                    bitmapInfo: variant == "tinted" ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)!
// Flip so y goes down.
ctx.translateBy(x: 0, y: S); ctx.scaleBy(x: 1, y: -1)

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: cs, components: [r, g, b, a])! }
func gray(_ w: CGFloat) -> CGColor { CGColor(gray: w, alpha: 1) }

// Background
switch variant {
case "light":
    let g = CGGradient(colorsSpace: cs, colors: [rgb(0.36, 0.16, 0.85), rgb(0.10, 0.36, 0.90)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: S, y: S), options: [])
case "dark":
    let g = CGGradient(colorsSpace: cs, colors: [rgb(0.10, 0.08, 0.22), rgb(0.04, 0.10, 0.25)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: S, y: S), options: [])
default:
    ctx.setFillColor(gray(0)); ctx.fill(CGRect(x: 0, y: 0, width: S, height: S))
}

// Shield
let shield = CGMutablePath()
let cx = S / 2, top: CGFloat = 190, bottom: CGFloat = 860, half: CGFloat = 300
shield.move(to: CGPoint(x: cx, y: top))
shield.addCurve(to: CGPoint(x: cx + half, y: top + 90), control1: CGPoint(x: cx + 110, y: top + 60), control2: CGPoint(x: cx + 220, y: top + 85))
shield.addLine(to: CGPoint(x: cx + half, y: 470))
shield.addCurve(to: CGPoint(x: cx, y: bottom), control1: CGPoint(x: cx + half, y: 680), control2: CGPoint(x: cx + 150, y: 800))
shield.addCurve(to: CGPoint(x: cx - half, y: 470), control1: CGPoint(x: cx - 150, y: 800), control2: CGPoint(x: cx - half, y: 680))
shield.addLine(to: CGPoint(x: cx - half, y: top + 90))
shield.addCurve(to: CGPoint(x: cx, y: top), control1: CGPoint(x: cx - 220, y: top + 85), control2: CGPoint(x: cx - 110, y: top + 60))
shield.closeSubpath()
let shieldColor: CGColor = variant == "tinted" ? gray(1) : (variant == "dark" ? rgb(0.80, 0.78, 1.0) : rgb(1, 1, 1))
ctx.saveGState()
if variant == "light" { ctx.setShadow(offset: CGSize(width: 0, height: 18), blur: 40, color: rgb(0, 0, 0.2, 0.35)) }
ctx.addPath(shield); ctx.setFillColor(shieldColor); ctx.fillPath()
ctx.restoreGState()

// Chat bubble inside the shield
let inner: CGColor = variant == "tinted" ? gray(0.35) : (variant == "dark" ? rgb(0.16, 0.12, 0.36) : rgb(0.30, 0.22, 0.85))
let bubble = CGMutablePath()
let bRect = CGRect(x: cx - 175, y: 350, width: 350, height: 250)
bubble.addRoundedRect(in: bRect, cornerWidth: 70, cornerHeight: 70)
ctx.addPath(bubble); ctx.setFillColor(inner); ctx.fillPath()
// tail, filled on its own so it can't cut a hole in the bubble
let tail = CGMutablePath()
tail.move(to: CGPoint(x: cx - 110, y: bRect.maxY - 20))
tail.addLine(to: CGPoint(x: cx - 145, y: bRect.maxY + 70))
tail.addLine(to: CGPoint(x: cx - 30, y: bRect.maxY - 20))
tail.closeSubpath()
ctx.addPath(tail); ctx.fillPath()

// Lock inside the bubble
let lockColor = shieldColor
let body = CGRect(x: cx - 62, y: 462, width: 124, height: 96)
ctx.addPath(CGPath(roundedRect: body, cornerWidth: 20, cornerHeight: 20, transform: nil)); ctx.setFillColor(lockColor); ctx.fillPath()
ctx.setStrokeColor(lockColor); ctx.setLineWidth(22); ctx.setLineCap(.round)
let shackle = CGMutablePath()
shackle.move(to: CGPoint(x: cx - 38, y: 466))
shackle.addLine(to: CGPoint(x: cx - 38, y: 432))
shackle.addArc(center: CGPoint(x: cx, y: 432), radius: 38, startAngle: .pi, endAngle: 0, clockwise: false)
shackle.addLine(to: CGPoint(x: cx + 38, y: 466))
ctx.addPath(shackle); ctx.strokePath()
// keyhole
ctx.setFillColor(inner)
ctx.fillEllipse(in: CGRect(x: cx - 14, y: 492, width: 28, height: 28))
ctx.fill(CGRect(x: cx - 6, y: 510, width: 12, height: 28))

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
