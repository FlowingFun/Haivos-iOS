import SwiftUI

struct PersonalizationSettings: View {
    var body: some View {
        GlassList {
            NavigationLink {
                MemoryList()
            } label: {
                FeatureRow(title: "用户与项目记忆", detail: "查看和修正不同范围的记忆", icon: "brain")
            }
            NavigationLink {
                MemoryList(havi: true)
            } label: {
                FeatureRow(title: "Havi 记忆", detail: "管理已保存的内容和自动记忆", icon: "bubble.left.and.text.bubble.right")
            }
        }.navigationTitle("个性化")
    }
}

enum Shortcut: String, CaseIterable {
    case none = "不固定"
    case projects = "项目"
    case office = "办公"
    case extensions = "扩展"
    case memories = "记忆"
    case models = "模型"
    case computers = "电脑会话"
    case library = "知识库"
    case schedule = "定时任务"
    case results = "成果"
    case workbook = "工作簿"
    var symbol: String {
        switch self {
        case .none: "minus.circle"
        case .projects: "folder"
        case .extensions: "puzzlepiece.extension"
        case .office: "doc.richtext"
        case .memories: "brain"
        case .models: "cpu"
        case .computers: "desktopcomputer"
        case .library: "books.vertical"
        case .schedule: "calendar"
        case .results: "doc.on.doc"
        case .workbook: "tablecells"
        }
    }
    @ViewBuilder var screen: some View {
        switch self {
        case .none: EmptyView()
        case .projects: Projects()
        case .office: OfficeHub()
        case .extensions: ExtensionCatalog()
        case .memories: MemoryList()
        case .models: ModelDirectory()
        case .computers: Devices()
        case .library: Management(kind: .library)
        case .schedule: Management(kind: .schedule)
        case .results: Inventory(mode: .results)
        case .workbook: Inventory(mode: .books)
        }
    }
}

struct Palette {
    static let choices: [(String, UInt32)] = [
        ("默认", 0x30313c), ("天空蓝", 0x0082c5), ("湖水蓝", 0x177c9f), ("海洋蓝", 0x346daa), ("宝石蓝", 0x344ed0),
        ("松石青", 0x007c71), ("森林绿", 0x267d43), ("抹茶绿", 0x4f7b38), ("牛油果绿", 0x677800),
        ("丁香紫", 0x9663b8), ("薰衣草紫", 0x7264bd), ("鸢尾花紫", 0x8346d5), ("桑葚紫", 0xab448d),
        ("樱花粉", 0xb64e86), ("玫瑰粉", 0xc23e63), ("莓果红", 0xb42b4c), ("朱红", 0xd03629),
        ("向日葵黄", 0xa36d00), ("琥珀橙", 0xbe5e08), ("暖橙", 0xc3502e), ("可可棕", 0x976747),
    ]
    static func foreground(_ name: String) -> Color {
        // Graphite inverts with the system appearance. Colored swatches keep a white glyph.
        name == "默认" ? .paper : .white
    }
    static func fill(_ name: String) -> Color {
        if name == "默认" { return .graphite }
        let hex = choices.first { $0.0 == name }?.1 ?? choices[0].1
        func component(_ value: UInt32) -> Double { Double(value & 255) / 255 }
        return Color(red: component(hex >> 16), green: component(hex >> 8), blue: component(hex))
    }
    static func color(_ name: String) -> Color {
        if name == "默认" { return Color.brand }
        let hex = choices.first { $0.0 == name }?.1 ?? choices[0].1
        return Color(
            uiColor: UIColor { trait in
                let mix = trait.userInterfaceStyle == .dark ? CGFloat(0.37) : 0
                func component(_ value: UInt32) -> CGFloat { CGFloat(value & 255) / 255 * (1 - mix) + mix }
                return UIColor(red: component(hex >> 16), green: component(hex >> 8), blue: component(hex), alpha: 1)
            })
    }
}

struct Customization: View {
    let showPinned: Bool
    let showAccent: Bool
    @AppStorage("pinned") var pinned = Shortcut.none
    @AppStorage("accent") var accent = "默认"
    var body: some View {
        if showPinned {
            Picker(selection: $pinned) {
                ForEach(Shortcut.allCases, id: \.self) { key in Label(key.rawValue, systemImage: key.symbol).tag(key) }
            } label: {
                Label("底栏快捷入口", systemImage: "pin")
            }
        }
        if showAccent {
            NavigationLink {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 14)], spacing: 20) {
                        ForEach(Palette.choices.indices, id: \.self) { i in
                            let label = Palette.choices[i].0
                            Button {
                                accent = label
                            } label: {
                                VStack(spacing: 10) {
                                    Circle().fill(Palette.fill(label)).frame(width: 45, height: 45)
                                        .overlay {
                                            if label == accent {
                                                Image(systemName: "checkmark").font(.headline.bold()).foregroundStyle(
                                                    Palette.foreground(label))
                                            }
                                        }
                                    Text(label == "默认" ? "石墨 · 默认" : label).font(.footnote).fontWeight(
                                        label == accent ? .bold : .regular)
                                }.padding(8).frame(maxWidth: .infinity)
                            }.buttonStyle(GlassPress(radius: 20))
                                .accessibilityAddTraits(label == accent ? .isSelected : [])
                        }
                    }.padding(22).frame(maxWidth: 700)
                }.background { GlassCanvas() }.navigationTitle("强调色")
            } label: {
                HStack {
                    Label("强调色", systemImage: "paintpalette")
                    Spacer()
                    Circle().fill(Palette.color(accent)).frame(width: 17, height: 17)
                    Text(accent == "默认" ? "石墨" : accent).foregroundStyle(Color.subtext)
                }
            }
        }
    }
}
