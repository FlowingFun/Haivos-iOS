import SwiftUI

// Controls follow Dynamic Type. Chat reading preferences only apply to
// transcript content, so changing the body size never moves the navigation.
enum InterfaceText {
    case section, row, emphasizedRow, detail, metadata, time, input, question

    var font: Font {
        switch self {
        case .section: .body.weight(.semibold)
        case .row: .body
        case .emphasizedRow: .body.weight(.medium)
        case .detail: .subheadline
        case .metadata: .footnote
        case .time: .footnote.monospacedDigit()
        case .input: .body
        case .question: .title3.weight(.semibold)
        }
    }

    var leading: CGFloat {
        switch self {
        case .input: 0
        case .detail, .question: 3
        case .row, .emphasizedRow, .section: 2
        case .metadata, .time: 1
        }
    }
}

extension View {
    func interfaceText(_ role: InterfaceText) -> some View {
        font(role.font).lineSpacing(role.leading)
    }
}

// Keep native list selection, swipe actions, VoiceOver and keyboard navigation.
extension View {
    fileprivate func workspacePage(grouped: Bool = false) -> some View {
        self.scrollContentBackground(.hidden)
            .listSectionSpacing(14)
            .contentMargins(.top, 10, for: .scrollContent)
            .listRowSeparatorTint(Color.ink.opacity(0.13))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .scrollDismissesKeyboard(.interactively)
            .background { GlassCanvas(context: grouped ? .grouped : .workspace) }
    }

    func surface(_ radius: CGFloat = 20) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self.background { GroupSurface().clipShape(shape) }
    }

    func coverRow() -> some View {
        listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
}

// Standalone previews and queued messages only. List sections use the page canvas.
private struct GroupSurface: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if solid || contrast == .increased {
            Color.sheetSurface
        } else {
            Color.sheetSurface.opacity(scheme == .light ? 0.53 : 0.66)
        }
    }
}

extension EnvironmentValues {
    @Entry var conservePower = false
}

// A single highlight for the whole placeholder. No animation per row or
// timer for a quick cache hit, a background scene or a low-power device.
struct ListPlaceholder: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.conservePower) private var lowPower
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var delayed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<4, id: \.self) { index in
                HStack(spacing: 12) {
                    Circle().frame(width: 24, height: 24)
                    Capsule().frame(height: 14).frame(maxWidth: index.isMultiple(of: 2) ? 180 : 132)
                }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        }.foregroundStyle(Color.ink.opacity(0.10))
            .overlay {
                if delayed && phase == .active && !reduced && !lowPower {
                    TimelineView(.animation(minimumInterval: 1.0 / 24)) { tick in
                        let t = tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                        LinearGradient(colors: [.clear, Color.paper.opacity(0.65), .clear],
                                       startPoint: UnitPoint(x: t * 2 - 1, y: 0.5),
                                       endPoint: UnitPoint(x: t * 2, y: 0.5))
                    }.blendMode(.sourceAtop)
                }
            }
            .compositingGroup()
            .opacity(delayed ? 1 : 0)
            .animation(reduced || lowPower ? nil : .easeOut(duration: 0.12), value: delayed)
            .frame(maxWidth: 740, alignment: .leading)
            .padding(.horizontal, 20).padding(.top, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false).accessibilityElement(children: .ignore).accessibilityLabel("正在加载")
            .task {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                delayed = true
            }
    }
}

struct PageLoading: View {
    var body: some View {
        ProgressView().tint(Color.subtext).accessibilityLabel("正在加载")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .allowsHitTesting(false)
    }
}

struct GlassList<Rows: View>: View {
    var loading = false
    var placeholder = false
    @ViewBuilder var rows: () -> Rows
    var body: some View {
        List {
            rows().listRowBackground(Color.clear).listRowSeparator(.hidden).listSectionSeparator(.hidden)
        }
        .listStyle(.grouped)
        .opacity(loading ? 0 : 1).allowsHitTesting(!loading).accessibilityHidden(loading)
        .workspacePage()
        .overlay {
            if loading {
                if placeholder { ListPlaceholder() } else { PageLoading() }
            }
        }
    }
}

struct GlassForm<Rows: View>: View {
    var loading = false
    @ViewBuilder var rows: () -> Rows
    var body: some View {
        Form {
            rows().listRowBackground(Color.sheetSurface)
                .listRowSeparatorTint(Color.line)
                .listSectionSeparator(.hidden)
        }
        .opacity(loading ? 0 : 1).allowsHitTesting(!loading).accessibilityHidden(loading)
        .workspacePage(grouped: true)
        .overlay { if loading { PageLoading() } }
    }
}

struct Glyph: View {
    let symbol: String
    var color: Color = .graphite
    var size: CGFloat = 38
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.47, weight: .medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(color).frame(width: size, height: size)
            .background(
                LinearGradient(
                    colors: [color.opacity(0.05), color.opacity(0.115)],
                    startPoint: .topTrailing, endPoint: .bottomLeading),
                in: RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
            ).accessibilityHidden(true)
    }
}

// NavigationLink owns the trailing navigation indicator. For in-place details
// the indicator belongs to the title, before metadata and status.
struct DetailTitle: View {
    let title: String
    let expanded: Bool
    var available = true

    var body: some View {
        // Inline, nonbreaking separation keeps the symbol on the last line
        // of a wrapped title, even with accessibility text sizes.
        let arrow = Text(Image(systemName: expanded ? "chevron.down" : "chevron.forward"))
            .font(.caption2.weight(.semibold)).foregroundColor(.quiet)
        let label = Text(verbatim: title)
        return (available ? Text("\(label)\u{00a0}\(arrow)") : label)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(Text(verbatim: title))
    }
}

struct DetailFold<Content: View>: View {
    let title: String
    var icon = ""
    var detail = ""
    var status = ""
    var changes: (added: Int, removed: Int)? = nil
    var compact = false
    var available = true
    @ViewBuilder var content: () -> Content
    @ScaledMetric(relativeTo: .callout) private var iconWidth: CGFloat = 22
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if available {
            Button {
                withAnimation(reduced ? nil : .snappy(duration: 0.2)) { expanded.toggle() }
            } label: {
                heading
            }
            .buttonStyle(RowPress())
            .accessibilityValue(expanded ? "已展开" : "已收起")
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            #if DEBUG
            .onAppear {
                let scene = ProcessInfo.processInfo.environment["GALLERY"]
                if (scene == "modelsOpen" && title == "通用助手") || ((scene == "activityOpenDiff" || scene == "fileReview") && changes != nil) {
                    expanded = true
                }
            }
            #endif
            if expanded {
                // Keep child controls as separate List rows so navigation,
                // destructive buttons and text fields retain their own targets.
                content()
            }
        } else {
            heading
        }
    }

    private var heading: some View {
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if !icon.isEmpty {
                    Image(systemName: icon).font(.callout).foregroundStyle(Color.graphite)
                        .frame(width: iconWidth).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    DetailTitle(title: title, expanded: expanded, available: available)
                        .interfaceText(compact ? .metadata : .row)
                        .foregroundStyle(compact ? Color.subtext : Color.ink)
                    if !detail.isEmpty {
                        Text(detail).interfaceText(.metadata).foregroundStyle(Color.subtext).lineLimit(type.isAccessibilitySize ? nil : 2)
                    }
                }
            }
            if !status.isEmpty || changes != nil {
                if !type.isAccessibilitySize { Spacer(minLength: 0) }
                if let changes {
                    HStack(spacing: 5) {
                        Text("+\(changes.added)").foregroundStyle(Color.positive)
                        Text("−\(changes.removed)").foregroundStyle(Color.issue)
                    }.font(.caption.monospacedDigit()).layoutPriority(1)
                } else {
                    StatusPill(status: status).layoutPriority(1)
                        .padding(.leading, type.isAccessibilitySize && !icon.isEmpty ? iconWidth + 10 : 0)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, compact ? 0 : 7)
        .frame(maxWidth: .infinity, minHeight: compact ? 32 : 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct FeatureRow: View {
    var title: String
    var detail = ""
    var icon: String
    var tint: Color = .graphite
    var query = ""
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 24
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 19)).foregroundStyle(tint)
                .frame(width: iconWidth).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                SearchMatchText(text: title, query: query).interfaceText(.row).foregroundStyle(Color.ink)
                if !detail.isEmpty {
                    SearchMatchText(text: detail, query: query).interfaceText(.detail).foregroundStyle(Color.subtext).lineLimit(3)
                }
            }
            Spacer(minLength: 0)
        }.padding(.vertical, detail.isEmpty ? 0 : 2).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

struct AccountAvatar: View {
    @Environment(Session.self) private var session
    var size: CGFloat
    var body: some View {
        if let image = session.profile.avatar {
            Image(uiImage: image).renderingMode(.original).resizable().scaledToFill()
                .frame(width: size, height: size).clipShape(Circle()).accessibilityHidden(true)
        } else {
            Text(String(session.displayName.prefix(1)).uppercased()).font(.system(size: size * (size > 44 ? 0.35 : 0.43), weight: .semibold))
                .foregroundStyle(Color.adaptive(0x1a5446, 0x1a5446)).frame(width: size, height: size)
                .background(Color.adaptive(0xcfe2dd, 0xcfe2dd), in: Circle()).accessibilityHidden(true)
        }
    }
}

struct StatusPill: View {
    let status: String
    var tint: Color {
        switch status {
        case "enabled", "ready", "succeeded", "completed", "complete", "connected", "accepted": .positive
        case "active", "running", "in_progress", "queued", "starting": .graphite
        case "needs_input", "waiting", "pending", "blocked", "awaiting_review", "needs_attention", "budget_limited":
            .caution
        case "failed", "error", "interrupted": .issue
        default: .subtext
        }
    }
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(tint).frame(width: 6, height: 6)
            Text(statusName(status)).font(.caption.weight(.semibold)).foregroundStyle(tint)
        }.padding(.horizontal, 7).padding(.vertical, 3)
            .background(tint.opacity(0.11), in: Capsule())
            .accessibilityElement(children: .combine)
    }
}

struct StatePanel: View {
    let title: String
    let detail: String
    var symbol = "tray"
    var havi = false
    var body: some View {
        VStack(spacing: 6) {
            if havi {
                HaviPortrait(size: 82)
            } else {
                Glyph(symbol: symbol, color: .graphite, size: 46).padding(.bottom, 2)
            }
            Text(title).interfaceText(.emphasizedRow).foregroundStyle(Color.ink)
            if !detail.isEmpty {
                Text(detail).interfaceText(.detail).foregroundStyle(Color.subtext).multilineTextAlignment(.center)
            }
        }.multilineTextAlignment(.center).padding(.vertical, 22).padding(.horizontal, 16).frame(maxWidth: .infinity)
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
}

// Match the settings root without changing forms used by the workspace.
struct SettingsList<Rows: View>: View {
    var loading = false
    @ViewBuilder var rows: () -> Rows

    var body: some View {
        List {
            rows().listRowBackground(Color.sheetSurface)
                .listRowSeparatorTint(Color.ink.opacity(0.10))
                .listRowInsets(EdgeInsets(top: 4, leading: 15, bottom: 4, trailing: 15))
        }
        .listStyle(.insetGrouped).listSectionSpacing(24)
        .environment(\.defaultMinListRowHeight, ControlMetrics.settingsRow)
        .scrollContentBackground(.hidden).background(GlassCanvas(context: .grouped))
        .preference(key: HideWorkspaceTabs.self, value: true)
        .navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar)
        .scrollDismissesKeyboard(.interactively)
        .opacity(loading ? 0 : 1).allowsHitTesting(!loading).accessibilityHidden(loading)
        .overlay { if loading { ListPlaceholder() } }
    }
}

struct ReadingSettings: View {
    @AppStorage("textSize") var size = ReplyTypography.defaultBody
    @AppStorage("codeSize") var codeSize = ReplyTypography.defaultCode
    @AppStorage("spacing") var spacing = 5.0
    @AppStorage("showTools") var showTools = true
    @AppStorage("wideChat") var wide = false
    var body: some View {
        SettingsList {
            Section("预览") {
                FormattedReply(source: "明天先检查 `Haivos` 的更新。\n\n- 核对 iOS 版本号\n- 测试离线草稿")
                Text(verbatim: "let message = \"Haivos\"").reading(code: true)
            }
            Section {
                Stepper("正文字号  \(Int(size))", value: $size, in: 14...25)
                Stepper("代码字号  \(Int(codeSize))", value: $codeSize, in: 11...22)
                Stepper("行距调节  \(Int(spacing))", value: $spacing, in: 0...12)
                Toggle("在宽屏上展开会话", isOn: $wide)
                Toggle("显示工具执行过程", isOn: $showTools)
            }
            Button("恢复默认值") {
                size = ReplyTypography.defaultBody
                codeSize = ReplyTypography.defaultCode
                spacing = 5
                showTools = true
                wide = false
            }.glassButton()
        }.navigationTitle("阅读与排版")
    }
}

extension EnvironmentValues {
    @Entry var haviTypography = false
}

struct ReadingPreferences: DynamicProperty {
    @Environment(\.haviTypography) private var havi
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    @AppStorage("textSize") private var size = ReplyTypography.defaultBody
    @AppStorage("spacing") private var spacing = 5.0

    var typography: ReplyTypography {
        ReplyTypography(bodySize: size, scale: scale, spacing: spacing, havi: havi)
    }
}

extension ReplyTypography {
    func nativeFont(level: Int, cell: Bool = false, bold: Bool = false) -> UIFont {
        UIFont.systemFont(ofSize: size(level: level, cell: cell),
                          weight: bold || level > 0 ? .semibold : .regular)
    }

    func textStyle(level: Int = 0, cell: Bool = false, bold: Bool = false) -> ReadingLine {
        let font = nativeFont(level: level, cell: cell, bold: bold)
        let height = lineHeight(level: level, cell: cell, natural: font.lineHeight)
        return ReadingLine(font: font, height: height, tracking: 0.1 * scale)
    }
}

struct ReadingLine: ViewModifier {
    let font: UIFont
    let height: CGFloat
    let tracking: CGFloat

    func body(content: Content) -> some View {
        let extra = max(0, height - font.lineHeight)
        content.font(Font(font)).tracking(tracking)
            .lineSpacing(extra).padding(.vertical, extra / 2)
    }
}

struct ReadingStyle: ViewModifier {
    let code: Bool
    var preferences = ReadingPreferences()
    @AppStorage("codeSize") private var codeSize = ReplyTypography.defaultCode

    func body(content: Content) -> some View {
        let type = preferences.typography
        if code {
            let points = codeSize * type.scale
            content.modifier(ReadingLine(font: .monospacedSystemFont(ofSize: points, weight: .regular),
                                         height: points * 18 / 13, tracking: 0.2 * type.scale))
        } else {
            content.modifier(type.textStyle())
        }
    }
}
extension View {
    func reading(code: Bool = false) -> some View { modifier(ReadingStyle(code: code)) }
}

extension JSON {
    var displayTitle: String { self.display_name.string.or(self.title.string.or(self.name.string.or(id))) }
    var shortDate: String {
        let raw = self.updated_at.string.or(self.created_at.string)
        if let date = raw.serverDate { return date.formatted(.relative(presentation: .named)) }
        return String(raw.prefix(16)).replacingOccurrences(of: "T", with: " ")
    }
}

struct RemoteList<Rows: View>: View {
    let path: String
    var revision = 0
    @ViewBuilder var rows: (JSON) -> Rows
    @Environment(Session.self) private var session
    @State private var response: JSON?
    @State private var error = ""
    @State private var loadedPath = ""
    @State private var errorPath = ""
    @State private var generation = 0
    var body: some View {
        let failed = errorPath == path && !error.isEmpty
        GlassList(loading: (response == nil || loadedPath != path) && !failed, placeholder: true) {
            if failed {
                Notice(error)
                Button("重新加载") { Task { await fetch() } }.glassButton()
            }
            if let response, loadedPath == path {
                rows(response)
            }
        }.task(id: path + "#\(revision)") { await fetch() }.refreshable { await fetch() }
    }
    func fetch() async {
        generation += 1
        let ticket = generation
        error = ""
        do {
            let value = try await session.api.call(path)
            guard !Task.isCancelled, ticket == generation else { return }
            response = value
            loadedPath = path
            error = ""
        } catch {
            guard !Task.isCancelled && ticket == generation else { return }
            errorPath = path
            self.error = error.localizedDescription
        }
    }
}
