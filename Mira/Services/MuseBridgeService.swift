import Foundation

/// The app's side of the Mira server's MCP bridge, which lets an outside AI
/// agent (such as Meta's Muse) read the schedule and suggest plans.
struct MuseBridgeService: Sendable {
    struct Status: Decodable, Sendable {
        var connected: Bool
        var keyCreatedAt: String?
        var snapshotAt: String?
        var pendingProposals: Int
    }

    struct Connection: Decodable, Sendable {
        var key: String
        var endpoint: String
    }

    struct Proposal: Decodable, Identifiable, Sendable {
        var id: String
        var title: String
        var start: String
        var end: String
        var allDay: Bool
        var note: String?
    }

    var service: MiraAccountService = .shared

    static let enabledKey = "mira.muse.enabled"

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    func status() async throws -> Status {
        try await service.sendJSON("v1/mcp/status", method: "GET", body: nil as String?)
    }

    /// A new key replaces the old one on the server; it is shown only once.
    func issueKey() async throws -> Connection {
        try await service.sendJSON("v1/mcp/key", method: "POST", body: nil as String?)
    }

    func revokeKey() async throws {
        struct Done: Decodable { var ok: Bool }
        let _: Done = try await service.sendJSON("v1/mcp/key", method: "DELETE", body: nil as String?)
    }

    func upload(_ snapshot: MuseBridgeSnapshot) async throws {
        struct Done: Decodable { var ok: Bool }
        let _: Done = try await service.sendJSON("v1/mcp/snapshot", method: "PUT", body: snapshot, timeout: 60)
    }

    func pendingProposals() async throws -> [Proposal] {
        struct Response: Decodable { var proposals: [Proposal] }
        let response: Response = try await service.sendJSON("v1/mcp/proposals", method: "GET", body: nil as String?)
        return response.proposals
    }

    func acknowledge(_ ids: [String]) async throws {
        struct Body: Encodable { var ids: [String] }
        struct Done: Decodable { var acknowledged: Int }
        let _: Done = try await service.sendJSON("v1/mcp/proposals/ack", method: "POST", body: Body(ids: ids))
    }
}
