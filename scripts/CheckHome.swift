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
    print("Checked composer in \(path) (\(yellow)/\(sampled))")
}
