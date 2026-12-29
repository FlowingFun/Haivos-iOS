// Run on macOS after capturing the simulator. A failed SwiftUI layer render
// draws a large yellow rectangle with a red prohibition sign over native views.
import AppKit

for path in CommandLine.arguments.dropFirst() {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    guard let image = NSBitmapImageRep(data: data) else { fatalError("Unreadable screenshot: \(path)") }
    let width = image.pixelsWide
    let height = image.pixelsHigh
    let file = URL(fileURLWithPath: path).lastPathComponent
    if ["sidebar.png", "sidebarDark.png", "sidebarAccent.png", "sidebarAccentDark.png"].contains(file) {
        // The tint alone can pass even if the composited glass covers the
        // label. Sample inside all three disks, away from shadows and rims.
        let dark = file.hasSuffix("Dark.png")
        func checkGlyph(_ name: String, _ left: Int, _ right: Int, light: Bool) {
            var count = 0
            var foreground = 0
            for y in stride(from: height * 923 / 1000, to: height * 949 / 1000, by: 3) {
                for x in stride(from: width * left / 1000, to: width * right / 1000, by: 3) {
                    guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    count += 1
                    if light ? c.greenComponent > 0.75 : c.greenComponent < 0.40 { foreground += 1 }
                }
            }
            guard count > 0 && foreground * 20 > count else { fatalError("Missing \(name) in \(file)") }
            print("Checked \(name) in \(file) (\(foreground)/\(count))")
        }
        checkGlyph("new label", 116, 290, light: !dark || file.contains("Accent"))
        checkGlyph("search icon", 712, 777, light: dark)
        checkGlyph("settings icon", 843, 910, light: dark)
        if !file.contains("Accent") { continue }

        // Check the lower leading action, not another tinted control elsewhere.
        let purple = path.hasSuffix("/sidebarAccentDark.png")
        var matches = 0
        for y in stride(from: height * 87 / 100, to: height, by: 5) {
            for x in stride(from: width / 12, to: width / 3, by: 5) {
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let r = color.redComponent, g = color.greenComponent, b = color.blueComponent
                let tealFill = g > 0.35 && g > r + 0.25 && abs(g - b) < 0.15
                let purpleFill = b > 0.65 && b > r + 0.15 && r > g + 0.12
                if purple ? purpleFill : tealFill { matches += 1 }
            }
        }
        guard matches > width * height / 10_000 else { fatalError("Missing new chat accent in \(path)") }
        print("Checked sidebar accent in \(path) (\(matches) samples)")
        continue
    }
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
    if path.hasSuffix("/composeDark.png") {
        // The enabled send disk sits in a single 46 pt row just above the tabs.
        // A cached five-line measurement shifts the whole disk up by about 30 pt.
        var count = 0
        var totalY = 0
        for y in stride(from: height * 74 / 100, to: height * 90 / 100, by: 4) {
            for x in stride(from: width * 84 / 100, to: width * 96 / 100, by: 4) {
                guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.greenComponent > 0.65 else { continue }
                totalY += y
                count += 1
            }
        }
        guard count > 40, totalY / count > height * 84 / 100 else {
            fatalError("Short draft moved the send button out of the compact row in \(path)")
        }
        print("Checked compact draft send button at y=\(totalY / count)")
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
