import Foundation

enum SettingsEntry: String, CaseIterable {
    case profile = "账号 个人资料与用量 头像 显示名称 昵称 模型用量 Token"
    case appearance = "通用 外观与布局 浅色模式 深色模式 跟随系统 主题 黑夜 白天 夜间 暗色"
    case accent = "通用 外观与布局 强调色 颜色 配色"
    case reading = "通用 阅读与排版 字体 字号 正文 代码 行距 宽屏 工具执行过程"
    case pinned = "通用 底栏快捷入口 标签栏 固定工具 固定功能"
    case memories = "个性化 记忆管理 记忆库 用户与项目记忆 用户记忆 项目记忆 长期偏好"
    case havi = "个性化 记忆管理 Havi 记忆 Havi记忆 自动记忆"
    case browser = "安全与数据 Havi 网页接管 清除云端网页登录状态 浏览器"
    case password = "安全与数据 账号安全 更改密码 修改密码"
    case logout = "退出登录 注销登录 登出"

    static func results(for query: String, name: String) -> [Self] {
        let search = ListSearch(query)
        return allCases.filter { search.matches($0.rawValue) || ($0 == .profile && search.matches(name)) }
    }
}

enum Shortcut: String, CaseIterable {
    case none = "不固定"
    case projects = "项目"
    case extensions = "扩展"
    case memories = "记忆"
    case models = "模型"
    case computers = "电脑会话"
    case library = "知识库"
    case schedule = "定时任务"

    // The built-in tabs use 0, 1 and 2. A shortcut keeps its selection when
    // the other pin is changed, removed or moved ahead of it.
    var tabID: Int { 2 + (Self.allCases.firstIndex(of: self) ?? 0) }
}

// The original single shortcut is already a valid one-element value.
struct PinnedShortcuts: RawRepresentable, Equatable {
    static let limit = 2
    private(set) var items: [Shortcut] = []
    var rawValue: String { items.isEmpty ? Shortcut.none.rawValue : items.map(\.rawValue).joined(separator: "|") }
    var full: Bool { items.count == Self.limit }

    init() {}
    init(rawValue: String) {
        for part in rawValue.split(separator: "|") {
            guard let item = Shortcut(rawValue: String(part)), item != .none, !items.contains(item) else { continue }
            items.append(item)
            if full { break }
        }
    }

    mutating func toggle(_ item: Shortcut) {
        if item == .none { items.removeAll() }
        else if items.contains(item) { items.removeAll { $0 == item } }
        else if !full { items.append(item) }
    }

    mutating func replace(_ old: Shortcut, with new: Shortcut) {
        guard let index = items.firstIndex(of: old), new != .none, !items.contains(new) else { return }
        items[index] = new
    }
}

// A shortcut is a destination, not a second copy of a tool's navigation stack.
enum WorkspaceTab: Identifiable, Equatable {
    case home, havi, tool(Shortcut), more

    var id: Int {
        switch self {
        case .home: 0
        case .havi: 1
        case .tool(let item): item.tabID
        case .more: 2
        }
    }

    var title: String {
        switch self {
        case .home: "首页"
        case .havi: "Havi"
        case .tool(let item): item.rawValue
        case .more: "更多"
        }
    }
}

extension PinnedShortcuts {
    var tabs: [WorkspaceTab] {
        [.home, .havi] + items.map(WorkspaceTab.tool) + [.more]
    }
}
