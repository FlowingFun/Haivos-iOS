import SwiftUI

struct WorkspaceHeaderButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.medium)).foregroundStyle(Color.ink)
            .frame(width: 42, height: 42).contentShape(Circle())
            .floatingLens().modifier(PressFeedback(surface: .glass, pressed: configuration.isPressed))
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }
}

struct MenuGlyph: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule().frame(width: 18, height: 2)
            Capsule().frame(width: 12, height: 2)
        }.foregroundStyle(.primary).frame(width: 42, height: 42).contentShape(Circle())
    }
}

// Native toolbar groups add a glass capsule around custom labels on iOS 26.
// The menu owns one circular lens. The account photo fills its own circle.
struct WorkspaceHeader: ToolbarContent {
    let sidebar: () -> Void
    let identifier: String
    var showAccount = true
    var settings: (() -> Void)? = nil

    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            menu.sharedBackgroundVisibility(.hidden)
            if showAccount { account.sharedBackgroundVisibility(.hidden) }
        } else {
            menu
            if showAccount { account }
        }
    }

    private var menu: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(action: sidebar) { MenuGlyph() }
                .buttonStyle(WorkspaceHeaderButton())
                .accessibilityLabel("打开侧栏").accessibilityIdentifier(identifier)
        }
    }

    private var account: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Group {
                if let settings {
                    Button(action: settings) { avatar }
                } else {
                    NavigationLink { Preferences() } label: { avatar }
                }
            }
            .buttonStyle(IconPress())
            .accessibilityLabel("设置").accessibilityIdentifier("workspace-account")
        }
    }

    private var avatar: some View {
        AccountAvatar(size: 42).frame(width: 44, height: 44).contentShape(Circle())
    }
}
