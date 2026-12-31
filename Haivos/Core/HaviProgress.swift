import Foundation

// Only the active conversation can drive the header. Older finished turns,
// background tasks and unrelated unread badges never start an animation.
enum HaviProgress: String, Equatable {
    case idle = ""
    case sending = "正在发送"
    case queued = "排队中"
    case processing = "处理中"
    case replying = "正在回复"
    case waiting = "等你确认"
    case stopping = "正在停止"
    case stopped = "已停止"
    case finished = "已完成"
    case failed = "未完成"

    var transient: Bool { self == .finished || self == .stopped || self == .failed }

    static func resolve(status: String?, hasOutput: Bool, needsInput: Bool, previousStatus: String?) -> Self {
        if status == "stopping" { return .stopping }
        if needsInput || status == "waiting" { return .waiting }
        if status == "queued" { return .queued }
        if status == "running" { return hasOutput ? .replying : .processing }
        switch previousStatus {
        case "succeeded", "completed", "complete": return .finished
        case "cancelled", "canceled", "interrupted", "stopped": return .stopped
        case "failed", "error": return .failed
        default: return .idle
        }
    }
}
