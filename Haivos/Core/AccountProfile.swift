import Foundation
#if canImport(SwiftUI)
    import Observation
#endif

// One instance per signed-in session. An upload invalidates in-flight reads
// even when the picker causes a foreground refresh.
#if canImport(SwiftUI)
    @Observable
#endif
@MainActor final class AccountProfile<Picture> {
    private(set) var name = ""
    private(set) var avatar: Picture?
    private var version = ""
    private var revision = 0

    func rename(_ value: String) {
        revision += 1
        name = value
    }

    func uploaded(_ picture: Picture, url: String) {
        revision += 1
        avatar = picture
        version = url
    }

    func refresh(api: Service, load: (String) async throws -> Picture) async throws {
        revision += 1
        let read = revision
        let result = try await api.call("/haivos/profile")
        guard read == revision, !Task.isCancelled else { return }
        name = result.display_name.string
        let url = result.avatar_url.string
        guard !url.isEmpty else {
            avatar = nil
            version = ""
            return
        }
        // Only use the version, never send credentials to a supplied URL.
        let stamp = URLComponents(string: url)?.queryItems?.first { $0.name == "v" }?.value ?? ""
        if !stamp.isEmpty && version == url && avatar != nil { return }
        let picture = try await load("/haivos/profile/avatar" + (stamp.isEmpty ? "" : "?v=" + stamp.escaped))
        guard read == revision, !Task.isCancelled else { return }
        avatar = picture
        version = url
    }
}
