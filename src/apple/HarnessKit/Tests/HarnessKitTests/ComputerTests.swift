import Foundation
import Testing
@testable import HarnessKit

struct ComputerTests {
    @Test func anEntryGivesTheAddressOfItsService() {
        let mac = Computer(name: "Mac", host: "127.0.0.1", port: 47615, token: "abc")
        #expect(mac.endpoint == Endpoint(url: URL(string: "ws://127.0.0.1:47615/ws")!, token: "abc"))
        let proxied = Computer(name: "Mac", host: "mac.example.ts.net", port: 443, secure: true, token: "abc")
        #expect(proxied.endpoint?.url.absoluteString == "wss://mac.example.ts.net:443/ws")
        #expect(Computer(host: "fd7a::1", token: "abc").endpoint?.url.absoluteString == "ws://[fd7a::1]:47615/ws")
    }

    @Test func anEntryWithAPartMissingGivesNone() {
        #expect(Computer(host: "mac", token: "").endpoint == nil)
        #expect(Computer(host: "", token: "abc").endpoint == nil)
        #expect(Computer(host: "mac", port: 0, token: "abc").endpoint == nil)
        #expect(Computer(host: "not a name", token: "abc").endpoint == nil)
    }

    @Test func anAddressIsTakenAsTypedOrPasted() {
        var computer = Computer(port: 5000)
        computer.take(address: " desk.local ")
        #expect(computer.host == "desk.local" && computer.port == 5000 && !computer.secure)
        computer.take(address: "100.64.0.7:47700")
        #expect(computer.host == "100.64.0.7" && computer.port == 47700)
        computer.take(address: "https://mac.example.ts.net")
        #expect(computer.host == "mac.example.ts.net" && computer.port == 443 && computer.secure)
        computer.take(address: "ws://desk:8080/ws")
        #expect(computer.host == "desk" && computer.port == 8080 && !computer.secure)
        computer.take(address: "ws://[fd7a::1]")
        #expect(computer.host == "fd7a::1" && computer.port == Computer.defaultPort)
        computer.take(address: "fd7a::2")
        #expect(computer.host == "fd7a::2" && computer.port == Computer.defaultPort)
    }

    @Test func aPairingLinkCarriesTheWholeEntry() throws {
        let mac = Computer(name: "M5 Air", host: "mac.example.ts.net", port: 443, secure: true, token: "0f&=?")
        let link = try #require(mac.link)
        let read = try #require(Computer(link: link))
        #expect(read.name == mac.name && read.host == mac.host && read.port == 443 && read.secure && read.token == mac.token)
        let plain = try #require(Computer(link: URL(string: "harness://pair?host=desk&token=abc")!))
        #expect(plain.port == Computer.defaultPort && !plain.secure && plain.name.isEmpty)
        #expect(Computer(link: URL(string: "harness://search")!) == nil)
        #expect(Computer(link: URL(string: "https://pair?host=desk")!) == nil)
    }

    @Test func theTokenStaysOutOfWhatIsSaved() throws {
        let mac = Computer(name: "Mac", host: "mac", token: "secret")
        let saved = String(decoding: try JSONEncoder().encode(mac), as: UTF8.self)
        #expect(!saved.contains("secret"))
        let read = try JSONDecoder().decode(Computer.self, from: Data(saved.utf8))
        #expect(read.id == mac.id && read.host == "mac" && read.token.isEmpty)
    }
}
