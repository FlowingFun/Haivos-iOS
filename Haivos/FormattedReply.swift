import SwiftUI

// Isolate finished Markdown from token updates and keyboard focus changes.
struct FormattedReply: View, Equatable {
    let source: String
    var plain = false
    var body: some View {
        if plain {
            Text(verbatim: source).reading().textSelection(.enabled)
        } else {
            formatted
        }
    }
    private var formatted: some View {
        let blocks = ReplyBlock.split(source)
        return VStack(alignment: .leading, spacing: 13) {
            ForEach(blocks.indices, id: \.self) { index in
                render(blocks[index])
            }
        }.textSelection(.enabled)
    }
    private func inline(_ value: String) -> Text {
        if value.utf8.count > 100_000 { return Text(verbatim: value) }
        let parsed = try? AttributedString(
            markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return Text(parsed ?? AttributedString(value))
    }
    @ViewBuilder private func render(_ block: ReplyBlock) -> some View {
        switch block {
        case .body(let value):
            inline(value).reading()
        case .heading(let value, let level):
            inline(value).font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline).padding(.top, 3)
        case .quote(let value):
            inline(value).reading().foregroundStyle(Color.subtext).padding(.leading, 12).overlay(alignment: .leading) {
                Capsule().fill(Color.graphite.opacity(0.45)).frame(width: 3)
            }
        case .rule: Divider()
        case .code(let language, let value):
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(language.or("代码")).font(.caption.monospaced()).foregroundStyle(Color.subtext)
                    Spacer()
                    CopyControl(value: value, label: "复制代码").buttonStyle(GlassPress(radius: 22))
                }
                ScrollView(.horizontal) { Text(verbatim: value).reading(code: true) }
            }.padding(15).background(Color.panel, in: RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16).strokeBorder(Color.line, lineWidth: 0.6).allowsHitTesting(false))
        case .table(let rows):
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows.indices, id: \.self) { row in
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(rows[row].indices, id: \.self) { col in
                                inline(rows[row][col]).font(row == 0 ? .subheadline.bold() : .subheadline)
                                    .frame(width: 145, alignment: .leading).padding(10)
                            }
                        }.background(row == 0 ? Color.inset : (row % 2 == 0 ? Color.mist : Color.clear))
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
    }
}
