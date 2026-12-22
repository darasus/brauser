import Foundation
import Testing
@testable import Brauser

struct AddressTests {
    @Test(arguments: [
        ("example.com", "https://example.com"),
        ("example.com/Some/Path?q=1#Top", "https://example.com/Some/Path?q=1#Top"),
        ("  www.example.co.uk ", "https://www.example.co.uk"),
        ("HTTP://Example.com", "HTTP://Example.com"),
        ("example.com:8443/a", "https://example.com:8443/a"),
        ("localhost", "http://localhost"),
        ("localhost:3000", "http://localhost:3000"),
        ("localhost:3000/app?x=1", "http://localhost:3000/app?x=1"),
        ("shop.localhost:5173", "http://shop.localhost:5173"),
        ("127.0.0.1:8080", "http://127.0.0.1:8080"),
        ("[::1]:3000", "http://[::1]:3000"),
        ("192.168.1.4", "http://192.168.1.4"),
        ("printer.local", "http://printer.local"),
        ("devbox:9000", "http://devbox:9000"),
    ])
    func opensAddresses(_ typed: String, _ expected: String) {
        #expect(Address.url(typed: typed)?.absoluteString == expected)
    }

    @Test(arguments: [
        "", "   ", "weather amsterdam", "what is example.com", "node.js", "package.json", "swift", "3.14", "1.2.3.4.5",
        "me@example.com", "c++", "note: buy milk", "localhost:99999", "time:12x", "https://",
    ])
    func searchesForTheRest(_ typed: String) {
        #expect(Address.url(typed: typed) == nil)
    }

    @Test func knowsThisComputer() {
        for local in ["http://localhost:3000", "https://localhost", "http://a.b.localhost/x", "http://127.0.0.1", "http://127.1.2.3:80", "http://[::1]:5173"] {
            #expect(Address.isLocal(URL(string: local)), "\(local)")
        }
        for other in ["https://example.com", "http://192.168.1.4:3000", "https://localhost.example.com", "https://notlocalhost", "file:///localhost"] {
            #expect(!Address.isLocal(URL(string: other)), "\(other)")
        }
        #expect(!Address.isLocal(nil))
    }

    @Test func shortAddresses() throws {
        func short(_ text: String) throws -> String { Address.short(try #require(URL(string: text))) }
        #expect(try short("https://www.example.com/") == "example.com")
        #expect(try short("http://localhost:3000/a/") == "localhost:3000/a/")
        #expect(try short("https://example.com/a%20b") == "example.com/a b")
    }

    @Test func searchesAreEncoded() {
        #expect(SearchEngine.google.url(for: "a&b = c+d?#").absoluteString == "https://www.google.com/search?q=a%26b%20%3D%20c%2Bd%3F%23")
        for engine in SearchEngine.allCases { #expect(engine.url(for: "x y").scheme == "https") }
    }
}
