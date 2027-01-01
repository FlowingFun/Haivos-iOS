import SwiftUI

extension Shortcut {
    // The grid keeps its enamel tiles. Both navigation surfaces share
    // a pair of monochrome template drawings on HomeMark's 26 pt grid.
    @MainActor func navigationImage(active: Bool) -> Image {
        let name: String
        switch self {
        case .none: return Image(systemName: "minus.circle")
        case .projects: name = "NavProjects"
        case .extensions: name = "NavExtensions"
        case .memories: name = "NavMemory"
        case .models: name = "NavModels"
        case .computers: name = "NavComputer"
        case .library: name = "NavLibrary"
        case .schedule: name = "NavSchedule"
        }
        return Image(active ? name + "Filled" : name)
    }

    @MainActor var cardGlyph: CardGlyph {
        switch self {
        case .none: CardGlyph(symbol: "minus.circle", tone: .slate)
        case .projects: CardGlyph(symbol: "folder", tone: .sky)
        case .extensions: CardGlyph(symbol: "puzzlepiece.extension", tone: .mint)
        case .memories: CardGlyph(symbol: "brain", tone: .violet)
        case .models: CardGlyph(symbol: "cpu", tone: .rose)
        case .computers: CardGlyph(symbol: "terminal", tone: .indigo)
        case .library: CardGlyph(symbol: "books.vertical", tone: .amber)
        case .schedule: CardGlyph(symbol: "clock", tone: .violet, round: true)
        }
    }

    @MainActor var symbol: String { cardGlyph.symbol }

    @ViewBuilder var screen: some View {
        switch self {
        case .none: EmptyView()
        case .projects: Projects()
        case .extensions: ExtensionCatalog()
        case .memories: MemoryList()
        case .models: ModelDirectory()
        case .computers: Devices()
        case .library: Management(kind: .library)
        case .schedule: Management(kind: .schedule)
        }
    }
}

extension Palette {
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

struct SettingLabel: View {
    let title: String
    let icon: String
    let query: String

    init(_ title: String, icon: String, query: String) {
        self.title = title
        self.icon = icon
        self.query = query
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: ControlMetrics.glyph))
                .frame(width: 23, height: 24).accessibilityHidden(true)
            SearchMatchText(text: title, query: query).interfaceText(.row)
                .multilineTextAlignment(.leading)
        }.frame(maxWidth: .infinity, minHeight: ControlMetrics.settingsRow, alignment: .leading)
            .contentShape(Rectangle())
    }
}

struct PinnedSetting: View {
    let query: String
    @Environment(Session.self) private var session

    var body: some View {
        Menu {
            ForEach(Shortcut.allCases, id: \.self) { item in
                let selected = item == .none ? session.shortcuts.items.isEmpty : session.shortcuts.items.contains(item)
                if session.shortcuts.full && !selected && item != .none {
                    Menu(item.rawValue, systemImage: item.symbol) {
                        ForEach(session.shortcuts.items, id: \.self) { old in
                            Button("替换“\(old.rawValue)”") { session.shortcuts.replace(old, with: item) }
                        }
                    }
                } else {
                    Button(item.rawValue, systemImage: selected ? "checkmark" : item.symbol) { session.shortcuts.toggle(item) }
                }
            }
        } label: {
            LabeledContent {
                Text(session.shortcuts.items.isEmpty ? Shortcut.none.rawValue : session.shortcuts.items.map(\.rawValue).joined(separator: "、"))
                    .foregroundStyle(Color.quiet)
            } label: {
                SettingLabel("底栏快捷入口", icon: "pin", query: query)
            }
        }.tint(Color.ink)
    }
}

struct AccentSetting: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let query: String
    @AppStorage("accent") private var accent = "默认"
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var expanded = false

    private var name: String { accent == "默认" ? "石墨" : accent }

    var body: some View {
        Button {
            withAnimation(reduced ? nil : .snappy(duration: 0.2)) { expanded.toggle() }
        } label: {
            let stacked = typeSize.isAccessibilitySize
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                SettingLabel("强调色", icon: "paintpalette", query: query)
                HStack(spacing: 8) {
                    Circle().fill(Palette.fill(accent)).frame(width: 12, height: 12)
                    Text(name).foregroundStyle(Color.subtext).interfaceText(.row)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .foregroundStyle(Color.subtext).rotationEffect(.degrees(expanded ? 90 : 0))
                }.padding(.leading, stacked ? 37 : 0).padding(.bottom, stacked ? 12 : 0)
            }.foregroundStyle(Color.ink).contentShape(Rectangle())
        }.accessibilityLabel("强调色").accessibilityValue(name + (expanded ? "，已展开" : "，已收起"))
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.environment["GALLERY"]?.hasPrefix("preferencesColors") == true {
                expanded = true
            }
        }
        #endif
        if expanded {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 8)], spacing: 8) {
                ForEach(Palette.choices.indices, id: \.self) { index in
                    let color = Palette.choices[index].0
                    Button { accent = color } label: {
                        Circle().fill(Palette.fill(color)).frame(width: 32, height: 32)
                            .overlay {
                                if color == accent {
                                    Image(systemName: "checkmark").font(.system(size: 16, weight: .bold))
                                        .foregroundStyle(Palette.foreground(color))
                                        .transition(reduced ? .identity : .opacity.combined(with: .scale(scale: 0.84)))
                                }
                            }
                            .animation(reduced ? nil : .snappy(duration: 0.18), value: color == accent)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(GlassPress(radius: 22))
                        .accessibilityLabel(color == "默认" ? "石墨，默认" : color)
                        .accessibilityAddTraits(color == accent ? .isSelected : [])
                }
            }.padding(.bottom, 8).sensoryFeedback(.selection, trigger: accent)
                .transition(.opacity)
        }
    }
}
