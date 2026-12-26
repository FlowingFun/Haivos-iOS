import SwiftUI

struct Glyph: View {
    let symbol: String
    var color: Color = .secondary
    var size: CGFloat = 38
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.48, weight: .medium))
            .foregroundStyle(color).frame(width: size, height: size)
            .background(color.opacity(0.115), in: RoundedRectangle(cornerRadius: size * 0.31))
            .accessibilityHidden(true)
    }
}

struct StatusPill: View {
    let status: String
    var tint: Color {
        switch status {
        case "ready", "succeeded", "completed", "complete", "connected", "accepted": .positive
        case "active", "running", "in_progress", "queued", "starting": .ocean
        case "needs_input", "waiting", "pending", "blocked", "awaiting_review", "needs_attention", "budget_limited":
            .caution
        case "failed", "error", "interrupted": .issue
        default: .secondary
        }
    }
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(tint).frame(width: 6, height: 6)
            Text(statusName(status)).font(.caption.weight(.medium)).foregroundStyle(Color.ink)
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
            if havi { HaviPortrait(size: 82) } else { Glyph(symbol: symbol, size: 48).padding(.bottom, 6) }
            Text(title).font(.headline)
            if !detail.isEmpty {
                Text(detail).font(.subheadline).foregroundStyle(Color.subtext).multilineTextAlignment(.center)
            }
        }.padding(.vertical, 32).padding(.horizontal, 12).frame(maxWidth: .infinity)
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
        Form {
            Section("预览") {
                Text("这是一段回复。调整字号与行距，找到适合自己的阅读方式。")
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
        List {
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
