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
            Image(systemName: "xmark").font(.body.weight(.semibold))
                .frame(width: 44, height: 44).contentShape(Circle())
        }.accessibilityLabel("关闭")
    }
}

struct GlassSearchField: View {
    @Binding var text: String
    let prompt: String
    var autofocus = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.subtext).accessibilityHidden(true)
            TextField(prompt, text: $text)
                .focused($focused).textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search).onSubmit { focused = false }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }.accessibilityLabel("清空搜索")
            }
        }
        .padding(.leading, 14).padding(.trailing, text.isEmpty ? 14 : 0).frame(minHeight: 44)
        .glassPanel(22, focused: focused).padding(.horizontal, 20).padding(.vertical, 6)
        .onAppear { if autofocus { focused = true } }
    }
}
