// Run on macOS after capturing the simulator. A failed SwiftUI layer render
// draws a large yellow rectangle with a red prohibition sign over native views.
import AppKit

for path in CommandLine.arguments.dropFirst() {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    guard let image = NSBitmapImageRep(data: data) else { fatalError("Unreadable screenshot: \(path)") }
    let width = image.pixelsWide
    let height = image.pixelsHigh
    var yellow = 0
    var sampled = 0
    // Sample the lower half to cover both the docked and keyboard-raised composer.
    for y in stride(from: height / 2, to: height, by: 8) {
        for x in stride(from: 0, to: width, by: 8) {
            guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            sampled += 1
            if color.redComponent > 0.92 && color.greenComponent > 0.65 && color.blueComponent < 0.18 {
                yellow += 1
            }
        }
    }
    guard sampled > 0, yellow * 100 < sampled else {
        fatalError("Check composer for unsupported rendering in \(path) (\(yellow)/\(sampled))")
    }
    if path.hasSuffix("/homeLoadingDark.png") {
        var foreground = 0
        for y in stride(from: height / 4, to: 3 * height / 4, by: 4) {
            for x in stride(from: width / 4, to: 3 * width / 4, by: 4) {
                if let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.redComponent > 0.5 {
                    foreground += 1
                }
            }
        }
        guard foreground > 20 else { fatalError("Missing welcome while waiting for conversations") }
    }
    print("Checked composer in \(path) (\(yellow)/\(sampled))")
}
