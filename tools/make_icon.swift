// make_icon.swift — MacRemoteDockAutoShow 应用图标生成器
// 用法: swift tools/make_icon.swift <像素尺寸> <输出png路径>
// 设计: 深色圆角方块 + 显示器轮廓 + 屏幕内 Dock 栏(4 彩色方块) + 右上角红色"被控直播"信号点
import AppKit

let size = Int(CommandLine.arguments[1]) ?? 1024
let outPath = CommandLine.arguments[2]
let s = CGFloat(size)

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                           isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: size, height: size)

NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx

let canvas = NSRect(x: 0, y: 0, width: s, height: s)

// ---- macOS 图标网格: 内容区 82.4%, 居中, 圆角 22.5% ----
let content = s * 0.824
let pad = (s - content) / 2
let rect = NSRect(x: pad, y: pad, width: content, height: content)
let radius = content * 0.225

let squircle = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
squircle.addClip()

// ---- 背景: 深蓝石墨渐变 ----
let bg = NSGradient(starting: NSColor(deviceRed: 0.149, green: 0.204, blue: 0.286, alpha: 1),
                    ending: NSColor(deviceRed: 0.043, green: 0.071, blue: 0.125, alpha: 1))!
bg.draw(in: canvas, angle: -90)

// 内缘高光
squircle.lineWidth = s * 0.006
NSColor(deviceWhite: 1.0, alpha: 0.10).setStroke()
squircle.stroke()

// ---- 显示器屏幕 ----
let screenW = s * 0.544
let screenH = s * 0.392
let screenX = (s - screenW) / 2
let screenY = s * 0.36
let screen = NSRect(x: screenX, y: screenY, width: screenW, height: screenH)
let screenPath = NSBezierPath(roundedRect: screen, xRadius: s * 0.045, yRadius: s * 0.045)

// 玻璃质感底
NSColor(deviceWhite: 1.0, alpha: 0.05).setFill()
screenPath.fill()
// 轮廓
NSColor(deviceWhite: 0.92, alpha: 0.85).setStroke()
screenPath.lineWidth = s * 0.018
screenPath.stroke()

// 支架
let standW = s * 0.16
let stand = NSBezierPath()
stand.move(to: NSPoint(x: (s - standW) / 2, y: screenY - s * 0.004))
stand.line(to: NSPoint(x: (s - standW * 0.7) / 2, y: screenY - s * 0.038))
stand.line(to: NSPoint(x: (s + standW * 0.7) / 2, y: screenY - s * 0.038))
stand.line(to: NSPoint(x: (s + standW) / 2, y: screenY - s * 0.004))
stand.close()
NSColor(deviceWhite: 0.92, alpha: 0.60).setFill()
stand.fill()

// ---- 屏幕内 Dock 栏(白色, 4 彩色方块) ----
let dockW = s * 0.42
let dockH = s * 0.078
let dockX = (s - dockW) / 2
let dockY = screenY + s * 0.052
let dock = NSRect(x: dockX, y: dockY, width: dockW, height: dockH)
NSColor(deviceWhite: 1.0, alpha: 0.95).setFill()
NSBezierPath(roundedRect: dock, xRadius: dockH * 0.32, yRadius: dockH * 0.32).fill()

let square = s * 0.042
let gap = (dockW - square * 4) / 5
let colors: [(CGFloat, CGFloat, CGFloat)] = [
    (0.16, 0.50, 0.95),  // 蓝
    (0.20, 0.75, 0.40),  // 绿
    (1.00, 0.62, 0.20),  // 橙
    (0.70, 0.45, 0.95),  // 紫
]
for (i, c) in colors.enumerated() {
    let x = dockX + gap + (square + gap) * CGFloat(i)
    let y = dockY + (dockH - square) / 2
    NSColor(deviceRed: c.0, green: c.1, blue: c.2, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: square, height: square),
                 xRadius: square * 0.22, yRadius: square * 0.22).fill()
}

// ---- 右上角红色"被控直播"信号点 + 弧线（整体落在屏幕内，不压边框）----
let dotC = NSPoint(x: screenX + screenW - s * 0.105, y: screenY + screenH - s * 0.10)
let dotR = s * 0.026
NSColor(deviceRed: 1.0, green: 0.27, blue: 0.27, alpha: 1).setFill()
NSBezierPath(ovalIn: NSRect(x: dotC.x - dotR, y: dotC.y - dotR, width: dotR * 2, height: dotR * 2)).fill()

for (waveR, alpha, w) in [(s * 0.044, CGFloat(0.9), s * 0.009),
                          (s * 0.064, CGFloat(0.45), s * 0.009)] {
    let arc = NSBezierPath()
    arc.appendArc(withCenter: dotC, radius: waveR,
                  startAngle: 15, endAngle: 80, clockwise: false)
    NSColor(deviceRed: 1.0, green: 0.27, blue: 0.27, alpha: alpha).setStroke()
    arc.lineWidth = w
    arc.lineCapStyle = .round
    arc.stroke()
}

ctx.flushGraphics()
NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    fputs("PNG encode failed\n", stderr); exit(1)
}
try! png.write(to: URL(fileURLWithPath: outPath))
print("written \(size)px -> \(outPath)")
