import Foundation

// Raw sRGB values are shared with the contrast tests. The default
// button inverts with system appearance instead of using its swatch.
enum Palette {
    struct Pair {
        let light: UInt32
        let dark: UInt32
        init(_ light: UInt32, _ dark: UInt32) {
            self.light = light
            self.dark = dark
        }
    }

    // Use the same values for embedded content and native text. Renderers
    // can change appearance without resubmitting a running program.
    static let ink = Pair(0x202129, 0xf2f3f7)
    static let subtext = Pair(0x626570, 0xadb0bc)
    static let graphite = Pair(0x2d2f39, 0xe4e6ee)
    static let paper = Pair(0xfafafc, 0x101115)
    static let panel = Pair(0xeef0f5, 0x272a32)
    static let line = Pair(0xdbdce5, 0x393c46)
    static let link = Pair(0x305688, 0xaccdfa)
    static let embeddedStyle: String = {
        let swatches = [("ink", ink), ("secondary", subtext), ("accent", graphite),
                        ("paper", paper), ("panel", panel), ("line", line), ("link", link)]
        func declarations(dark: Bool) -> String {
            swatches.map { name, pair in
                "--" + name + ":" + String(format: "#%06x", dark ? pair.dark : pair.light)
            }.joined(separator: ";")
        }
        return """
        :root{color-scheme:light dark;\(declarations(dark: false))}
        @media(prefers-color-scheme:dark){:root{\(declarations(dark: true))}}
        @media(prefers-contrast:more){:root{--ink:CanvasText;--line:CanvasText;--link:LinkText}}
        body{color:var(--ink)}a{color:var(--link)}
        """
    }()


    static let choices: [(String, UInt32)] = [
        ("默认", graphite.light), ("天空蓝", 0x0077b6), ("湖水蓝", 0x177c9f), ("海洋蓝", 0x346daa), ("宝石蓝", 0x344ed0),
        ("松石青", 0x007c71), ("森林绿", 0x267d43), ("抹茶绿", 0x4f7b38), ("牛油果绿", 0x677800),
        ("丁香紫", 0x8e59b1), ("薰衣草紫", 0x7264bd), ("鸢尾花紫", 0x8346d5), ("桑葚紫", 0xab448d),
        ("樱花粉", 0xb64e86), ("玫瑰粉", 0xc23e63), ("莓果红", 0xb42b4c), ("朱红", 0xd03629),
        ("向日葵黄", 0x996400), ("琥珀橙", 0xb35504), ("暖橙", 0xc3502e), ("可可棕", 0x976747),
    ]
}
