// Composes the frames written by `vibescroll film` into the README animation:
// the island on a desktop, a pointer, and a line saying what is happening.
// Run through scripts/make-demo.sh.
import AppKit

let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let fps = 50.0 / 3  // 6 hundredths a frame: GIF times are whole hundredths.
let size = CGSize(width: 1200, height: 640)

// MARK: What was filmed

var frames: [(time: Double, name: String)] = []
var marks: [String: Double] = [:]
for line in try! String(contentsOf: input.appendingPathComponent("index.txt"), encoding: .utf8).split(separator: "\n") {
    let parts = line.split(separator: " ")
    if parts[0] == "frame" { frames.append((Double(parts[1])!, String(parts[2]))) }
    else { marks[String(parts[2])] = Double(parts[1])! }
}
func at(_ name: String, _ offset: Double = 0) -> Double { marks[name]! + offset }

// MARK: The scene, in points from the top left

let captions: [(from: Double, text: String)] = [
    (0, "Every agent, beside the camera"),
    (at("waiting"), "Orange: one is waiting on you"),
    (at("open"), "Hover to see every session"),
    (at("fork"), "Fork a conversation in one click"),
    (at("drag", -0.5), "Drop in a session a teammate shared"),
    (at("card"), "Something to read while they work"),
    (at("close"), "Every agent, beside the camera"),
]
let rest = CGPoint(x: 900, y: 430), zipHome = CGPoint(x: 1090, y: 500)
let pointer: [(time: Double, point: CGPoint)] = [
    (0, rest), (at("open", -1.1), rest), (at("open", -0.3), CGPoint(x: 600, y: 40)),
    (at("fork", -1.3), CGPoint(x: 600, y: 40)), (at("fork", -0.4), CGPoint(x: 858, y: 161)),
    (at("fork", 0.7), CGPoint(x: 858, y: 161)), (at("drag", -0.7), zipHome),
    (at("drag", -0.55), zipHome), (at("drag", 0.35), CGPoint(x: 620, y: 240)),
    (at("drop", 0.7), CGPoint(x: 620, y: 240)), (at("card", -0.25), CGPoint(x: 469, y: 94)),
    (at("card", 1.0), CGPoint(x: 469, y: 94)), (at("card", 1.9), CGPoint(x: 900, y: 300)),
    (at("close", -0.7), CGPoint(x: 900, y: 300)), (at("close", 0.1), rest), (at("end"), rest),
]
let clicks = [at("fork", -0.12), at("card", -0.12)]

func ease(_ t: Double) -> Double { t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }
func pointerPosition(_ time: Double) -> CGPoint {
    guard let next = pointer.firstIndex(where: { $0.time > time }), next > 0 else { return rest }
    let a = pointer[next - 1], b = pointer[next]
    let t = ease((time - a.time) / max(b.time - a.time, 0.001))
    return CGPoint(x: a.point.x + (b.point.x - a.point.x) * t, y: a.point.y + (b.point.y - a.point.y) * t)
}

// MARK: Drawing

func color(_ hex: Int, _ alpha: Double = 1) -> NSColor {
    NSColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
            blue: Double(hex & 255) / 255, alpha: alpha)
}
func rounded(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ fill: NSColor) {
    fill.setFill()
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill()
}

/// Lines of "code" in an editor behind the island: the agent at work.
let code: [(indent: Double, widths: [Double])] = [
    (0, [90, 160, 60]), (28, [120, 210]), (28, [70, 130, 180]), (56, [240]), (56, [110, 90]),
    (28, [60]), (0, [40]), (0, [110, 190]), (28, [150, 120]), (28, [90, 230]), (28, [180]), (0, [40]),
]
let tints = [0xC4B5FD, 0xFFFFFF, 0x93C5FD]

func drawDesktop(_ time: Double, total: Double) {
    NSGradient(colors: [color(0x5C50A0), color(0x3566A0), color(0x178C90)])!
        .draw(in: NSRect(origin: .zero, size: size), angle: 20)
    color(0xFFFFFF, 0.16).setFill()
    NSRect(x: 0, y: 0, width: size.width, height: 64).fill(using: .sourceOver)
    rounded(150, 110, 900, 390, 16, color(0x0F172A, 0.42))
    for (index, hex) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
        rounded(172 + Double(index) * 24, 128, 13, 13, 6.5, color(hex, 0.9))
    }
    // Written once over the loop, and there again when it starts over.
    let shown = time / total * Double(code.count) * 1.15 + 5
    for (row, line) in code.enumerated() where Double(row) < shown {
        let progress = min(1, shown - Double(row))
        var x = 190 + line.indent
        for (index, width) in line.widths.enumerated() {
            let part = max(0, min(1, progress * Double(line.widths.count) - Double(index)))
            if part > 0 { rounded(x, 166 + Double(row) * 27, width * part, 10, 5, color(tints[(row + index) % 3], 0.34)) }
            x += width + 12
        }
    }
}

func drawCaption(_ time: Double) {
    guard let index = captions.lastIndex(where: { $0.from <= time }) else { return }
    let previousSame = index > 0 && captions[index - 1].text == captions[index].text
    let t = index == 0 || previousSame ? 1 : min(1, (time - captions[index].from) / 0.3)
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    NSAttributedString(string: captions[index].text, attributes: [
        .font: NSFont.systemFont(ofSize: 40, weight: .semibold),
        .foregroundColor: NSColor.white.withAlphaComponent(ease(t)), .paragraphStyle: style,
    ]).draw(in: NSRect(x: 0, y: 548 + 14 * (1 - ease(t)), width: size.width, height: 60))
}

func drawZip(_ time: Double) {
    let from = at("fork", 0.5), grabbed = at("drag", -0.55), dropped = at("drop")
    guard time > from, time < dropped else { return }
    var p = zipHome
    if time > grabbed { p = pointerPosition(time) }
    let alpha = min(1, (time - from) / 0.25)
    rounded(p.x - 30, p.y - 66, 60, 72, 9, color(0xFFFFFF, alpha))
    for row in 0..<4 { rounded(p.x - (row % 2 == 0 ? 6 : 0), p.y - 60 + Double(row) * 8, 6, 6, 1, color(0x64748B, alpha)) }
    let text = NSAttributedString(string: "ZIP", attributes: [
        .font: NSFont.systemFont(ofSize: 17, weight: .bold), .foregroundColor: color(0x3566A0, alpha)])
    text.draw(at: NSPoint(x: p.x - text.size().width / 2, y: p.y - 24))
}

func drawPointer(_ time: Double) {
    let p = pointerPosition(time)
    for click in clicks where time >= click && time < click + 0.4 {
        let t = (time - click) / 0.4, r = 8 + 22 * t
        color(0xFFFFFF, 0.9 * (1 - t)).setStroke()
        let ring = NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        ring.lineWidth = 3
        ring.stroke()
    }
    let arrow = NSBezierPath()
    for (index, q) in [(0, 0), (0, 31), (7, 25), (12, 36), (17, 34), (12, 23), (22, 23)].enumerated() {
        let point = NSPoint(x: p.x + Double(q.0), y: p.y + Double(q.1))
        index == 0 ? arrow.move(to: point) : arrow.line(to: point)
    }
    arrow.close()
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 4
    NSColor.white.setStroke(); arrow.stroke()
    NSColor.black.setFill(); arrow.fill()
}

// MARK: Frames

try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let total = at("end")
var current = 0
for number in 0..<Int(total * fps) {
    autoreleasepool {
        let time = Double(number) / fps
        while current + 1 < frames.count, frames[current + 1].time <= time { current += 1 }
        let island = NSBitmapImageRep(data: try! Data(contentsOf: input.appendingPathComponent(frames[current].name)))!
        let canvas = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let bitmap = NSGraphicsContext(bitmapImageRep: canvas)!
        bitmap.cgContext.translateBy(x: 0, y: size.height)
        bitmap.cgContext.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap.cgContext, flipped: true)
        drawDesktop(time, total: total)
        drawCaption(time)
        let w = Double(island.pixelsWide), h = Double(island.pixelsHigh)
        island.draw(in: NSRect(x: (size.width - w) / 2, y: 0, width: w, height: h), from: .zero,
                    operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        drawZip(time)
        drawPointer(time)
        try! canvas.representation(using: .png, properties: [:])!
            .write(to: output.appendingPathComponent(String(format: "d%04d.png", number)))
    }
}
