import SwiftUI

struct ReportLink: View {
    let item: JSON
    var body: some View {
        if !item.artifact_id.string.isEmpty && !item.artifact_version_id.string.isEmpty {
            NavigationLink("查看成果") {
                ResultPage(
                    id: item.artifact_id.string, version: item.artifact_version_id.string, title: "成果", book: false)
            }
        } else if !item.run_id.string.isEmpty {
            NavigationLink("查看任务") {
                WorkDetail(row: JSON(["id": item.run_id.string, "content": item.content.string]))
            }
        }
    }
}

struct Reports: View {
    @Environment(Session.self) var session
    let boot: JSON
    @State private var selected = ""
    @State private var generation = 0
    @State private var updates = [JSON]()
    @State private var next = 0
    @State private var error = ""
    @State private var readThrough = [String: Int]()
    @State private var marking = Set<String>()
    @State private var busy = false
    var body: some View {
        GlassList(loading: busy && updates.isEmpty) {
            Picker("会话", selection: $selected) {
                Text("主会话").tag("")
                ForEach(boot.conversations.items.filter { $0.kind.string == "topic" }) { row in
                    Text(row.title.string).tag(row.id)
                }
            }
            if !error.isEmpty { Notice(error) }
            let cursor = updates.reduce(0) { max($0, $1.event_cursor.number) }
            if cursor > (readThrough[current] ?? 0) {
                Button("将本会话进展标为已读") {
                    let id = current
                    guard marking.insert(id).inserted else { return }
                    Task {
                        defer { marking.remove(id) }
                        do {
                            try await session.api.call("/havi/read", ["conversation_id": id, "cursor": cursor])
                            readThrough[id] = cursor
                            if current == id { error = "" }
                        } catch { if current == id { self.error = error.localizedDescription } }
                    }
                }.glassButton().disabled(marking.contains(current))
            }
            ForEach(updates) { item in
                VStack(alignment: .leading, spacing: 8) {
                    Label(item.shortDate, systemImage: "clock").foregroundStyle(Color.subtext).font(
                        .caption.weight(.medium))
                    RichText(item.content.string)
                    ReportLink(item: item)
                }.padding(.vertical, 2)
            }
            if next > 0 { Button("更多进展") { Task { await load(next) } }.glassButton().disabled(busy) }
            if busy && !updates.isEmpty { ProgressView().frame(maxWidth: .infinity) }
            if !busy && updates.isEmpty && error.isEmpty {
                StatePanel(title: "暂时没有进展", detail: "这个会话有新进展时会显示在这里。", symbol: "bell")
            }
        }.task(id: selected) {
            error = ""
            updates = []
            next = 0
            await load()
        }
        .navigationTitle("进展通知").refreshable { await load() }
    }
    var current: String { selected.or(boot.main_conversation_id.string) }
    func load(_ before: Int = 0) async {
        let id = current
        generation += 1
        let ticket = generation
        busy = true
        defer { if ticket == generation { busy = false } }
        do {
            let result = try await session.api.call(
                "/havi/updates?conversation_id=" + id.escaped + (before == 0 ? "" : "&before=\(before)"))
            guard ticket == generation && current == id && !Task.isCancelled else { return }
            let previous = before == 0 ? [] : updates
            updates = previous + HaviPages.additions(result.itemsFromPage, after: previous)
            next = result.next_before.number == before ? 0 : result.next_before.number
            error = ""
        } catch { if ticket == generation && !Task.isCancelled && current == id { self.error = error.localizedDescription } }
    }
}

struct References: View {
    let summary: JSON

    private func links(for item: JSON) -> [JSON] {
        var seen = Set<String>()
        return (item.itemsFromPage + [item]).filter { entry in
            guard let url = URL(string: entry.url.string), url.host != nil,
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return false }
            return seen.insert(url.absoluteString).inserted
        }
    }

    var body: some View {
        let sources = summary.sources.items
        if !sources.isEmpty {
            DetailFold(title: "来源 · \(sources.count)", icon: "globe", compact: true) {
                ForEach(sources.indices, id: \.self) { index in
                    let item = sources[index]
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("\(index + 1)").font(.caption.monospacedDigit())
                                .frame(minWidth: 24, minHeight: 24).background(Color.primary.opacity(0.07), in: Capsule())
                            Text(item.scope.string.or(item.label.string.or("参考来源"))).font(.subheadline.weight(.medium))
                        }
                        if !item.status.string.isEmpty && item.status.string != "success" { Notice("未能完整读取") }
                        ForEach(links(for: item), id: \.url.string) { entry in
                            if let url = URL(string: entry.url.string) {
                                Link(destination: url) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(entry.title.string.or(url.host ?? entry.url.string)).lineLimit(2)
                                        if let host = url.host, !entry.title.string.isEmpty {
                                            Text(host).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                }
                            }
                        }
                    }.font(.callout).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
                }
            }.font(.subheadline)
        }
    }
}
