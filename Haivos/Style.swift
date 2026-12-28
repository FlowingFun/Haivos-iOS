import SwiftUI

// Keep native list selection, swipe actions, VoiceOver and keyboard navigation.
extension View {
    fileprivate func workspacePage() -> some View {
        self.scrollContentBackground(.hidden)
            .listSectionSpacing(20)
            .listRowSeparatorTint(Color.line)
            .navigationBarTitleDisplayMode(.inline)
            .environment(\.defaultMinListRowHeight, 52)
            .scrollDismissesKeyboard(.interactively)
            .background { GlassCanvas() }
    }

    func surface(_ radius: CGFloat = 20) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self.background { GroupSurface().clipShape(shape) }
            .overlay { LensRim(radius: radius) }
    }

    func coverRow() -> some View {
        listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
}

// Translucent grouped rows share a single backdrop. Native List and Form still
// own swipe actions, section corner masks, VoiceOver and text entry.
private struct GroupSurface: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if solid || contrast == .increased {
            Color.sheetSurface
        } else if scheme == .light {
            // Across rows, match stops horizontally so the section reads as one pane.
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(0.74), location: 0),
                    .init(color: .white.opacity(0.38), location: 0.08),
                    .init(color: .white.opacity(0.28), location: 0.44),
                    .init(color: .white.opacity(0.16), location: 0.79),
                    .init(color: .white.opacity(0.53), location: 1),
                ], startPoint: .leading, endPoint: .trailing
            )
            .overlay(alignment: .leading) { edge }
            .overlay(alignment: .trailing) { edge }
        } else {
            LinearGradient(
                stops: [
                    .init(color: Color.slate.opacity(0.17), location: 0),
                    .init(color: Color.sheetSurface.opacity(0.64), location: 0.09),
                    .init(color: Color.sheetSurface.opacity(0.46), location: 0.44),
                    .init(color: Color.sheetSurface.opacity(0.34), location: 0.79),
                    .init(color: Color.slate.opacity(0.10), location: 1),
                ],
                startPoint: .leading, endPoint: .trailing
            )
            .overlay(alignment: .leading) { edge }
            .overlay(alignment: .trailing) { edge }
        }
    }
    private var edge: some View {
        Color.white.opacity(scheme == .dark ? 0.10 : 0.87).frame(width: 1)
    }
}

struct GlassList<Rows: View>: View {
    @ViewBuilder var rows: () -> Rows
    var body: some View {
        List { rows().listRowBackground(GroupSurface()) }.workspacePage()
    }
}

struct GlassForm<Rows: View>: View {
    @ViewBuilder var rows: () -> Rows
    var body: some View {
        Form { rows().listRowBackground(GroupSurface()) }.workspacePage()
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

struct PageHeading: View {
    let title: String
    var detail = ""
    var symbol = ""
    var color = Color.graphite
    var body: some View {
        HStack(spacing: 14) {
            if !symbol.isEmpty { Glyph(symbol: symbol, color: color, size: 50) }
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.title2.bold()).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(Color.subtext) }
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 8).coverRow()
    }
}

struct FeatureRow: View {
    var title: String
    var detail = ""
    var icon: String
    var tint: Color = .graphite
    var body: some View {
        HStack(spacing: 13) {
            Glyph(symbol: icon, color: tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(Color.ink)
                if !detail.isEmpty {
                    Text(detail).font(.footnote).foregroundStyle(Color.subtext).lineLimit(3)
                }
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 7).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

struct AccountAvatar: View {
    @Environment(Session.self) private var session
    var size: CGFloat
    var body: some View {
        if let image = session.profile.avatar {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: size, height: size).clipShape(Circle()).accessibilityHidden(true)
        } else {
            Text(String(session.displayName.prefix(1)).uppercased()).font(.system(size: size * 0.43, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.paper).frame(width: size, height: size)
                .background(Color.ink, in: Circle()).accessibilityHidden(true)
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
        }.padding(.horizontal, 9).padding(.vertical, 5)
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
        VStack(spacing: 9) {
            if havi {
                HaviPortrait(size: 82)
            } else {
                Glyph(symbol: symbol, color: .graphite, size: 54).padding(.bottom, 6)
            }
            Text(title).font(.headline).foregroundStyle(Color.ink)
            if !detail.isEmpty {
                Text(detail).font(.subheadline).foregroundStyle(Color.subtext).multilineTextAlignment(.center)
            }
        }.multilineTextAlignment(.center).padding(.vertical, 34).padding(.horizontal, 16).frame(maxWidth: .infinity)
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
}

struct ReadingSettings: View {
    @AppStorage("textSize") var size = 17.0
    @AppStorage("codeSize") var codeSize = 14.0
    @AppStorage("spacing") var spacing = 5.0
    @AppStorage("showTools") var showTools = true
    @AppStorage("wideChat") var wide = false
    var body: some View {
        GlassForm {
            Section("预览") {
                Text("明天的日程已整理好。上午核对项目进展，下午留给文档和复盘。")
                    .font(.system(size: size)).lineSpacing(spacing)
                Text(verbatim: "let message = \"Haivos\"").font(.system(size: codeSize, design: .monospaced))
            }
            Section {
                Stepper("正文字号  \(Int(size))", value: $size, in: 14...25)
                Stepper("代码字号  \(Int(codeSize))", value: $codeSize, in: 11...22)
                Stepper("额外行距  \(Int(spacing))", value: $spacing, in: 0...12)
                Toggle("在宽屏上展开会话", isOn: $wide)
                Toggle("显示工具执行过程", isOn: $showTools)
            }
            Button("恢复默认值") {
                size = 17
                codeSize = 14
                spacing = 5
                showTools = true
                wide = false
            }
        }.navigationTitle("阅读与排版")
    }
}

struct ReadingStyle: ViewModifier {
    var code: Bool
    @ScaledMetric(relativeTo: .body) var factor: CGFloat = 1
    @AppStorage("textSize") var size = 17.0
    @AppStorage("codeSize") var codeSize = 14.0
    @AppStorage("spacing") var spacing = 5.0
    func body(content: Content) -> some View {
        content.font(.system(size: (code ? codeSize : size) * factor, design: code ? .monospaced : .default))
            .lineSpacing(code ? 2 : spacing)
    }
}
extension View {
    func reading(code: Bool = false) -> some View { modifier(ReadingStyle(code: code)) }
}

extension JSON {
    var displayTitle: String { self.display_name.string.or(self.title.string.or(self.name.string.or(id))) }
    var shortDate: String {
        let raw = self.updated_at.string.or(self.created_at.string)
        if let date = try? Date(raw, strategy: .iso8601) {
            return date.formatted(.relative(presentation: .named))
        }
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
    @State private var generation = 0
    var body: some View {
        GlassList {
            if !error.isEmpty {
                Notice(error)
                Button("重新加载") { Task { await fetch() } }
            }
            if let response, loadedPath == path {
                rows(response)
            } else if error.isEmpty {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }.task(id: path + "#\(revision)") { await fetch() }.refreshable { await fetch() }
    }
    func fetch() async {
        generation += 1
        let ticket = generation
        do {
            let value = try await session.api.call(path)
            guard !Task.isCancelled, ticket == generation else { return }
            response = value
            loadedPath = path
            error = ""
        } catch { if !Task.isCancelled && ticket == generation { self.error = error.localizedDescription } }
    }
}
