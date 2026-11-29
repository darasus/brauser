import Foundation
import Testing
@testable import Brauser

struct RealtimeTests {
    @Test func toolDefinitionsAreValidJSON() throws {
        #expect(JSONSerialization.isValidJSONObject(BrowserTools.definitions))
        let names = BrowserTools.definitions.compactMap { $0["name"] as? String }
        #expect(Set(names).count == names.count)
        #expect(names.contains("speak"))
        #expect(names.contains("look_at_page"))
    }

    @Test func everyToolHasAnObjectSchema() {
        for tool in BrowserTools.definitions {
            let parameters = tool["parameters"] as? [String: Any]
            #expect(parameters?["type"] as? String == "object", "\(tool["name"] ?? "?")")
            for key in (parameters?["required"] as? [String] ?? []) {
                #expect((parameters?["properties"] as? [String: Any])?[key] != nil, "\(tool["name"] ?? "?") requires \(key)")
            }
        }
    }

    @Test func confirmationWordsAreRecognised() {
        #expect(FastMatcher.confirmation("Yes.") == true)
        #expect(FastMatcher.confirmation("yeah go ahead") == true)
        #expect(FastMatcher.confirmation("go ahead") == true)
        #expect(FastMatcher.confirmation("No, cancel that") == false)
        #expect(FastMatcher.confirmation("Да, давай") == true)
        #expect(FastMatcher.confirmation("open the second link instead") == nil)
    }
}
