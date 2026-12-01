// Renders the .genea document icon (slice 88).
//
// Usage: swift scripts/render-document-icon.swift
//   reads:  GeneaLogicApp/DocumentIcon/DocumentIcon.svg (64 px and up)
//           GeneaLogicApp/DocumentIcon/DocumentIcon-small.svg (below 64 px)
//   writes: GeneaLogicApp/GeneaLogicApp/DocumentIcon.icns
//
// macOS only (AppKit draws the SVG; iconutil packs the .icns). The output is committed,
// so this runs only when the art changes and a build needs no extra step. The icon is a
// flat .icns because macOS draws a document type's icon file as given: Icon Composer's
// variants, and `UTTypeIcons`' badge and background, don't reach document icons
// (measured in slice 88). Run from the repository root.
//
// The tree mark in both SVGs is a copy of AppIcon.icon/Assets/genealogic-logo.svg. If
// the app icon's mark changes, copy it into both SVGs before re-running this, or the
// document icon keeps the old mark.

import AppKit

let sourceDir = URL(fileURLWithPath: "GeneaLogicApp/DocumentIcon", isDirectory: true)
let output = URL(fileURLWithPath: "GeneaLogicApp/GeneaLogicApp/DocumentIcon.icns")

func load(_ name: String) -> NSImage {
    let url = sourceDir.appendingPathComponent(name)
    guard let image = NSImage(contentsOf: url) else {
        FileHandle.standardError.write(Data("cannot read \(url.path)\n".utf8))
        exit(1)
    }
    return image
}

let full = load("DocumentIcon.svg")
let small = load("DocumentIcon-small.svg")

/// Draws `image` into a square bitmap `pixels` wide and returns its PNG bytes.
func png(_ image: NSImage, pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

/// Writes the iconset to a temporary folder and packs it into `output`. Returns
/// iconutil's exit status. The temporary folder goes on every path out, including a
/// thrown write error or an iconutil failure, which a top-level `defer` would skip.
func render() throws -> Int32 {
    let iconset = FileManager.default.temporaryDirectory
        .appendingPathComponent("DocumentIcon-\(UUID().uuidString).iconset", isDirectory: true)
    try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: iconset) }

    // The full stack is mush below 64 px, so those sizes get the small drawing.
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let pixels = points * scale
            let name =
                scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
            try png(pixels < 64 ? small : full, pixels: pixels)
                .write(to: iconset.appendingPathComponent(name))
        }
    }

    let iconutil = Process()
    iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    iconutil.arguments = ["-c", "icns", iconset.path, "-o", output.path]
    try iconutil.run()
    iconutil.waitUntilExit()
    return iconutil.terminationStatus
}

let status: Int32
do {
    status = try render()
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
guard status == 0 else { exit(status) }
print("wrote \(output.path)")
