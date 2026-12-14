import AppKit
import Foundation

// Renders the app icon (gradient squircle + white iPhone SF Symbol) as a
// PNG iconset in the directory given as argv[1]. Used by package-app.sh;
// `iconutil -c icns` turns the iconset into AppIcon.icns.
//
//   swift Scripts/make-app-icon.swift <iconset-dir>

guard CommandLine.arguments.count >= 2 else {
    FileHandle.standardError.write(Data("usage: make-app-icon.swift <iconset-dir>\n".utf8))
    exit(2)
}
let outDir = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let canvas: CGFloat = 1024
let base = NSImage(size: NSSize(width: canvas, height: canvas))
base.lockFocus()
let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.16, green: 0.45, blue: 0.98, alpha: 1),
    NSColor(calibratedRed: 0.55, green: 0.25, blue: 0.95, alpha: 1),
])!
gradient.draw(in: NSRect(x: 0, y: 0, width: canvas, height: canvas), angle: 90)
if let symbol = NSImage(systemSymbolName: "iphone", accessibilityDescription: nil)?
    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 430, weight: .regular)
        .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))) {
    let size = symbol.size
    let rect = NSRect(x: (canvas - size.width) / 2, y: (canvas - size.height) / 2,
                      width: size.width, height: size.height)
    symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
}
base.unlockFocus()

guard let tiff = base.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write(Data("failed to render base icon\n".utf8))
    exit(1)
}
try png.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("icon_512x512@2x.png"))

// iconset members: (filename, pixel size)
let members: [(String, CGFloat)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
]
for (name, px) in members {
    let img = NSImage(size: NSSize(width: px, height: px))
    img.lockFocus()
    base.draw(in: NSRect(x: 0, y: 0, width: px, height: px),
              from: NSRect(x: 0, y: 0, width: canvas, height: canvas),
              operation: .sourceOver, fraction: 1)
    img.unlockFocus()
    guard let t = img.tiffRepresentation,
          let r = NSBitmapImageRep(data: t),
          let p = r.representation(using: .png, properties: [:]) else { continue }
    try p.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name))
}
print("iconset written to \(outDir)")
