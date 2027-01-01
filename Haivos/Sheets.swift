import SwiftUI

extension View {
    func appSheet<Content: View>(
        isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) { content().sheetSurface() }
    }

    func appSheet<Item: Identifiable, Content: View>(
        item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        sheet(item: item, onDismiss: onDismiss) { content($0).sheetSurface() }
    }

    private func sheetSurface() -> some View {
        presentationDragIndicator(.hidden)
            .presentationBackground { GlassCanvas() }
    }
}

struct SheetClose: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Button { dismiss() } label: {
            // The toolbar or the floating button style owns the hit area.
            Image(systemName: "xmark").font(.body.weight(.medium))
        }.accessibilityLabel("关闭")
    }
}

struct PageSearch: ViewModifier {
    @Binding var query: String
    @Binding var searching: Bool
    let title: String
    let prompt: String
    @Environment(\.accessibilityReduceMotion) private var reduced

    func body(content: Content) -> some View {
        content
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        withAnimation(reduced ? nil : .snappy(duration: 0.2)) {
                            searching.toggle()
                            if !searching { query = "" }
                        }
                    } label: {
                        Image(systemName: searching ? "xmark" : "magnifyingglass")
                            .contentTransition(reduced ? .identity : .symbolEffect(.replace))
                    }.accessibilityLabel(searching ? "退出搜索" : title)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if searching {
                    GlassSearchField(text: $query, prompt: prompt, autofocus: true)
                        .transition(.opacity)
                }
            }
    }
}

struct GlassSearchField: View {
    @Binding var text: String
    let prompt: String
    var autofocus = false
    var submit: () -> Void = {}
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 21)).foregroundStyle(Color.subtext).accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundColor(.subtext))
                .textFieldStyle(.plain).interfaceText(.input).frame(minHeight: 44)
                .focused($focused).textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search).onSubmit { submit(); focused = false }
            if !text.isEmpty {
                Button { text = ""; focused = true } label: {
                    Image(systemName: "xmark.circle.fill").font(.body).foregroundStyle(Color.subtext)
                        .frame(width: 44, height: 44)
                }.buttonStyle(IconPress()).accessibilityLabel("清空搜索").transition(.opacity)
            }
        }
        .padding(.leading, 14).padding(.trailing, text.isEmpty ? 14 : 0).frame(minHeight: 44)
        .contentShape(Capsule()).onTapGesture { focused = true }
        .animation(reduced ? nil : .easeOut(duration: 0.15), value: text.isEmpty)
        .modifier(ComposerGlass(compact: true, focused: focused)).padding(.horizontal, 20).padding(.vertical, 6)
        .onAppear { if autofocus { focused = true } }
    }
}

// Keep user and server text literal, including Markdown punctuation.
struct SearchMatchText: View {
    @AppStorage("accent") private var accent = "默认"
    let text: String
    let query: String

    var body: some View {
        if query.isEmpty { Text(verbatim: text) } else { Text(highlighted) }
    }

    private var highlighted: AttributedString {
        let term = query.trimmed
        guard !term.isEmpty else { return AttributedString(text) }
        let highlight = Palette.color(accent).opacity(0.20)
        var result = AttributedString()
        var rest = text[...]
        while let range = rest.range(of: term, options: ListSearch.options),
              !range.isEmpty {
            result += AttributedString(String(rest[..<range.lowerBound]))
            var match = AttributedString(String(rest[range]))
            match.backgroundColor = highlight
            match.foregroundColor = Color.ink
            match.inlinePresentationIntent = .stronglyEmphasized
            result += match
            rest = rest[range.upperBound...]
        }
        result += AttributedString(String(rest))
        return result
    }
}
