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
    @State private var updates = [JSON]()
    @State private var next = 0
    @State private var error = ""
    @State private var read = false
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
            if !updates.isEmpty && !read {
                Button("将本会话进展标为已读") {
                    let cursor = updates.map { $0.event_cursor.number }.max() ?? 0
                    let id = current
                    Task {
                        do {
                            try await session.api.call("/havi/read", ["conversation_id": id, "cursor": cursor])
                            if current == id { read = true }
                        } catch { self.error = error.localizedDescription }
                    }
                }
            }
            ForEach(updates) { item in
                VStack(alignment: .leading, spacing: 8) {
                    Label(item.shortDate, systemImage: "clock").foregroundStyle(Color.subtext).font(
                        .caption.weight(.medium))
                    RichText(item.content.string)
                    ReportLink(item: item)
                }.padding(.vertical, 2)
            }
            if next > 0 { Button("更多进展") { Task { await load(next) } }.disabled(busy) }
            if busy && !updates.isEmpty { ProgressView().frame(maxWidth: .infinity) }
            if !busy && updates.isEmpty && error.isEmpty {
                StatePanel(title: "暂时没有进展", detail: "这个会话有新进展时会显示在这里。", symbol: "bell")
            }
        }.task(id: selected) {
            read = false
            updates = []
            next = 0
            await load()
        }
        .navigationTitle("进展通知").refreshable { await load() }
    }
    var current: String { selected.or(boot.main_conversation_id.string) }
    func load(_ before: Int = 0) async {
        let id = current
        busy = true
        defer { if id == current { busy = false } }
        do {
            let result = try await session.api.call(
                "/havi/updates?conversation_id=" + id.escaped + (before == 0 ? "" : "&before=\(before)"))
            guard current == id && !Task.isCancelled else { return }
            updates = (before == 0 ? [] : updates) + result.itemsFromPage
            next = result.next_before.number
            error = ""
        } catch { if !Task.isCancelled && current == id { self.error = error.localizedDescription } }
    }
}

struct References: View {
    let summary: JSON
    var body: some View {
        if !summary.sources.items.isEmpty {
            DetailFold(title: "参考来源 · \(summary.sources.items.count)", compact: true) {
                ForEach(summary.sources.items, id: \.call_id.string) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.scope.string.or(item.label.string)).foregroundStyle(Color.subtext)
                        if item.status.string != "success" { Notice("未能完整读取") }
                        ForEach(item.itemsFromPage + [item], id: \.url.string) { entry in
                            if let url = URL(string: entry.url.string), ["https", "http"].contains(url.scheme) {
                                Link(entry.title.string.or(url.host ?? entry.url.string), destination: url)
                            }
                        }
                    }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                }
            }.font(.subheadline)
        }
    }
}
