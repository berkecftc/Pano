import Foundation
import Testing
@testable import PanoCore

@Suite struct MCPTests {
    final class Box { var access = MCPServer.Access(enabled: true, history: false, write: false) }
    let store = try! Store(path: ":memory:")
    let box = Box()
    var server: MCPServer { MCPServer(store: store, access: { [box] in box.access }) }

    func send(_ method: String, _ params: [String: Any] = [:]) throws -> [String: Any] {
        let line = String(decoding: try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 7, "method": method, "params": params]), as: UTF8.self)
        let reply = try #require(server.handle(line))
        #expect(!reply.contains("\n"))
        let o = try #require(try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
        #expect(o["id"] as? Int == 7)
        return try #require(o["result"] as? [String: Any])
    }

    func call(_ tool: String, _ args: [String: Any] = [:]) throws -> (text: String, failed: Bool) {
        let r = try send("tools/call", ["name": tool, "arguments": args])
        return ((r["content"] as? [[String: Any]])?.first?["text"] as? String ?? "", r["isError"] as? Bool ?? false)
    }

    @Test func handshake() throws {
        #expect(try send("initialize", ["protocolVersion": "2025-03-26"])["protocolVersion"] as? String == "2025-03-26")
        #expect(try send("initialize", ["protocolVersion": "1999"])["protocolVersion"] as? String == "2025-06-18")
        #expect(server.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
        #expect(server.handle("bozuk")?.contains("-32700") == true)
        #expect(server.handle(#"{"jsonrpc":"2.0","id":1,"method":"yok"}"#)?.contains("-32601") == true)
    }

    @Test func historyIsHiddenUnlessAllowed() throws {
        let secret = try add(store, "gizli geçmiş")
        let item = try add(store, "ortak şablon")
        let board = try store.addBoard(name: "Şablonlar", color: 0)
        try store.pin(item.id, to: board.id)
        let found = try call("search_clips").text
        #expect(found.contains("ortak şablon") && !found.contains("gizli"))
        #expect(try call("search_clips", ["query": "gizli"]).text.contains("gizli") == false)
        #expect(try call("get_clip", ["id": secret.id]).failed)
        box.access.history = true
        #expect(try call("search_clips", ["query": "gizli"]).text.contains("gizli geçmiş"))
        #expect(try call("get_clip", ["id": secret.id]).text.contains("gizli geçmiş"))
        box.access.enabled = false
        #expect(try call("search_clips").failed)
        #expect(try call("list_boards").failed)
    }

    @Test func savingNeedsPermission() throws {
        #expect(try call("save_clip", ["text": "x"]).failed)
        #expect((try send("tools/list")["tools"] as? [Any])?.count == 3)
        box.access.write = true
        #expect((try send("tools/list")["tools"] as? [Any])?.count == 4)
        let board = try store.addBoard(name: "P", color: 0)
        #expect(try !call("save_clip", ["text": "taslak", "title": "Duyuru", "board_id": board.id]).failed)
        #expect(try store.items(board: board.id).map(\.title) == ["Duyuru"])
        #expect(try call("save_clip", ["text": "x", "board_id": "yok"]).failed)
        #expect(try call("save_clip", ["text": "  "]).failed)
    }
}
