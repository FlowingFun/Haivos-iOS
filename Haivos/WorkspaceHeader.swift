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
        }.foregroundStyle(Color.ink).frame(width: 42, height: 42).contentShape(Circle())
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

    // The ungrouped iOS 26 toolbar still adds a 4 pt inset on each
    // side. Align the controls with Havi without resizing their targets
    // or changing the navigation bar's safe area during a send.
    @Environment(\.layoutDirection) private var direction
    private var leadingShift: CGFloat {
        if #available(iOS 26.0, *) { return direction == .leftToRight ? -4 : 4 }
        return 0
    }

    private var menu: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(action: sidebar) { MenuGlyph() }
                .buttonStyle(WorkspaceHeaderButton())
                .accessibilityLabel("打开侧栏").accessibilityIdentifier(identifier)
                .offset(x: leadingShift)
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
            .offset(x: -leadingShift)
        }
    }

    private var avatar: some View {
        AccountAvatar(size: 42).frame(width: 44, height: 44).contentShape(Circle())
    }
}
