#!/usr/bin/env swift
import AppKit
import Foundation

_ = NSApplication.shared

let designSize: CGFloat = 1024
let resources = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources")
let iconset = resources.appendingPathComponent("AppIcon.iconset")
let icns = resources.appendingPathComponent("AppIcon.icns")

func render(size: Int, to url: URL) throws {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "Icon", code: 1)
    }

    bitmap.size = NSSize(width: size, height: size)
    guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw NSError(domain: "Icon", code: 2)
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let cg = context.cgContext
    cg.setAllowsAntialiasing(true)
    cg.interpolationQuality = .high
    cg.scaleBy(x: CGFloat(size) / designSize, y: CGFloat(size) / designSize)
    cg.clear(CGRect(x: 0, y: 0, width: designSize, height: designSize))

    // Background tile
    let backgroundRect = NSRect(x: 72, y: 72, width: 880, height: 880)
    let background = NSBezierPath(roundedRect: backgroundRect, xRadius: 196, yRadius: 196)

    NSGraphicsContext.saveGraphicsState()
    let backgroundShadow = NSShadow()
    backgroundShadow.shadowColor = NSColor.black.withAlphaComponent(0.32)
    backgroundShadow.shadowBlurRadius = 34
    backgroundShadow.shadowOffset = NSSize(width: 0, height: -14)
    backgroundShadow.set()

    let backgroundGradient = NSGradient(
        starting: NSColor(srgbRed: 0.23, green: 0.48, blue: 0.99, alpha: 1),
        ending: NSColor(srgbRed: 0.08, green: 0.20, blue: 0.68, alpha: 1)
    )!
    backgroundGradient.draw(in: background, angle: -72)
    NSGraphicsContext.restoreGraphicsState()

    NSColor.white.withAlphaComponent(0.16).setStroke()
    background.lineWidth = 2.5
    background.stroke()

    // Inner glow at the top of the tile
    NSGraphicsContext.saveGraphicsState()
    background.addClip()
    let glow = NSGradient(
        starting: NSColor.white.withAlphaComponent(0.24),
        ending: NSColor.white.withAlphaComponent(0.0)
    )!
    glow.draw(
        in: NSRect(x: backgroundRect.minX, y: backgroundRect.midY, width: backgroundRect.width, height: backgroundRect.height / 2),
        angle: -90
    )
    NSGraphicsContext.restoreGraphicsState()

    // White table card
    let cardRect = NSRect(x: 196, y: 214, width: 632, height: 596)
    let card = NSBezierPath(roundedRect: cardRect, xRadius: 62, yRadius: 62)

    NSGraphicsContext.saveGraphicsState()
    let cardShadow = NSShadow()
    cardShadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
    cardShadow.shadowBlurRadius = 26
    cardShadow.shadowOffset = NSSize(width: 0, height: -12)
    cardShadow.set()
    NSColor.white.setFill()
    card.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    card.addClip()

    let headerHeight: CGFloat = 126
    let headerRect = NSRect(
        x: cardRect.minX,
        y: cardRect.maxY - headerHeight,
        width: cardRect.width,
        height: headerHeight
    )
    NSColor(srgbRed: 0.87, green: 0.94, blue: 1.0, alpha: 1).setFill()
    headerRect.fill()

    let dividerColor = NSColor(srgbRed: 0.82, green: 0.87, blue: 0.95, alpha: 1)
    dividerColor.setStroke()
    let dividerWidth: CGFloat = 4

    let headerDivider = NSBezierPath()
    headerDivider.move(to: NSPoint(x: cardRect.minX, y: cardRect.maxY - headerHeight))
    headerDivider.line(to: NSPoint(x: cardRect.maxX, y: cardRect.maxY - headerHeight))
    headerDivider.lineWidth = dividerWidth
    headerDivider.stroke()

    let bodyTop = cardRect.maxY - headerHeight
    let bodyHeight = cardRect.height - headerHeight
    let rowHeight = bodyHeight / 3
    for row in 0..<2 {
        let y = bodyTop - rowHeight * CGFloat(row + 1)
        let line = NSBezierPath()
        line.move(to: NSPoint(x: cardRect.minX, y: y))
        line.line(to: NSPoint(x: cardRect.maxX, y: y))
        line.lineWidth = dividerWidth
        line.stroke()
    }

    let columnWidth = cardRect.width / 3
    for column in 1..<3 {
        let x = cardRect.minX + columnWidth * CGFloat(column)
        let line = NSBezierPath()
        line.move(to: NSPoint(x: x, y: cardRect.minY))
        line.line(to: NSPoint(x: x, y: bodyTop))
        line.lineWidth = dividerWidth
        line.stroke()
    }

    // Header labels
    let headerBarWidths: [CGFloat] = [116, 94, 104]
    for column in 0..<3 {
        let x = cardRect.minX + columnWidth * CGFloat(column) + 30
        let barRect = NSRect(x: x, y: cardRect.maxY - 81, width: headerBarWidths[column], height: 18)
        let bar = NSBezierPath(roundedRect: barRect, xRadius: 9, yRadius: 9)
        NSColor(srgbRed: 0.22, green: 0.43, blue: 0.84, alpha: column == 0 ? 0.95 : 0.68).setFill()
        bar.fill()
    }

    // Cell values
    let valueWidths: [[CGFloat]] = [
        [128, 78, 102],
        [92, 122, 76],
        [110, 86, 118]
    ]
    for row in 0..<3 {
        let rowCenter = bodyTop - rowHeight * (CGFloat(row) + 0.5)
        for column in 0..<3 {
            let x = cardRect.minX + columnWidth * CGFloat(column) + 28
            let barRect = NSRect(x: x, y: rowCenter - 10, width: valueWidths[row][column], height: 20)
            let bar = NSBezierPath(roundedRect: barRect, xRadius: 10, yRadius: 10)
            switch row {
            case 0:
                NSColor(srgbRed: 0.19, green: 0.55, blue: 0.94, alpha: 0.30).setFill()
            case 1:
                NSColor(srgbRed: 0.42, green: 0.52, blue: 0.66, alpha: 0.24).setFill()
            default:
                NSColor(srgbRed: 0.42, green: 0.52, blue: 0.66, alpha: 0.17).setFill()
            }
            bar.fill()
        }
    }

    // A small aqua marker to give the icon a focal point.
    let markerRect = NSRect(x: cardRect.maxX - 54, y: cardRect.minY + 36, width: 22, height: 22)
    let marker = NSBezierPath(ovalIn: markerRect)
    NSColor(srgbRed: 0.05, green: 0.72, blue: 0.62, alpha: 1).setFill()
    marker.fill()

    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.restoreGraphicsState()

    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "Icon", code: 3)
    }
    try png.write(to: url)
}

do {
    try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
    let entries: [(String, Int)] = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024)
    ]
    for (name, size) in entries {
        try render(size: size, to: iconset.appendingPathComponent(name))
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    process.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw NSError(domain: "Icon", code: 4)
    }

    try FileManager.default.removeItem(at: iconset)
    print("Wrote \(icns.path)")
} catch {
    FileHandle.standardError.write(Data("Icon generation failed: \(error)\n".utf8))
    exit(1)
}
