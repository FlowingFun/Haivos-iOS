// Raw sRGB values are shared with the contrast tests. The default
// button inverts with system appearance instead of using its swatch.
enum Palette {
    static let choices: [(String, UInt32)] = [
        ("默认", 0x30313c), ("天空蓝", 0x0077b6), ("湖水蓝", 0x177c9f), ("海洋蓝", 0x346daa), ("宝石蓝", 0x344ed0),
        ("松石青", 0x007c71), ("森林绿", 0x267d43), ("抹茶绿", 0x4f7b38), ("牛油果绿", 0x677800),
        ("丁香紫", 0x8e59b1), ("薰衣草紫", 0x7264bd), ("鸢尾花紫", 0x8346d5), ("桑葚紫", 0xab448d),
        ("樱花粉", 0xb64e86), ("玫瑰粉", 0xc23e63), ("莓果红", 0xb42b4c), ("朱红", 0xd03629),
        ("向日葵黄", 0x996400), ("琥珀橙", 0xb35504), ("暖橙", 0xc3502e), ("可可棕", 0x976747),
    ]
}
