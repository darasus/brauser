import Foundation
import Testing
import WebKit
@testable import Brauser

struct DownloadTests {
    @Test(arguments: [
        ("report.pdf", "report.pdf"),
        ("../../.ssh/config", "-..-.ssh-config"),
        (".hidden", "hidden"),
        ("a/b:c.txt", "a-b-c.txt"),
        ("photo\u{202E}gpj.exe", "photogpj.exe"),
        ("  ", "Download"),
        ("...", "Download"),
    ])
    func namesAreMadeSafe(_ suggested: String, _ expected: String) {
        #expect(Downloads.safeName(suggested) == expected)
    }

    @Test func longNamesKeepTheirEnding() {
        let name = Downloads.safeName(String(repeating: "é", count: 400) + ".pdf")
        #expect(name.hasSuffix(".pdf"))
        #expect(name.utf8.count <= 240)
    }

    @Test func neverOverAFileThatIsThere() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func take(_ name: String) throws -> String {
            let url = Downloads.freeURL(for: name, in: folder)
            try Data().write(to: url)
            return url.lastPathComponent
        }
        #expect(try take("a.pdf") == "a.pdf")
        #expect(try take("a.pdf") == "a 2.pdf")
        #expect(try take("a.pdf") == "a 3.pdf")
        #expect(try take("b.tar.gz") == "b.tar.gz")
        #expect(try take("b.tar.gz") == "b 2.tar.gz")
        #expect(try take("README") == "README")
        #expect(try take("README") == "README 2")
    }

    @Test func whatCountsAsADownload() throws {
        func response(_ status: Int, _ disposition: String?) throws -> HTTPURLResponse {
            let url = try #require(URL(string: "https://example.com/file"))
            let headers = disposition.map { ["Content-Disposition": $0] } ?? [:]
            return try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers))
        }
        #expect(try !PageNavigation.isDownload(response(200, nil), canShow: true))
        #expect(try PageNavigation.isDownload(response(200, nil), canShow: false))
        #expect(try PageNavigation.isDownload(response(200, "Attachment; filename=a.pdf"), canShow: true))
        #expect(try !PageNavigation.isDownload(response(200, "inline; filename=attachment.pdf"), canShow: true))
        #expect(try !PageNavigation.isDownload(response(404, "attachment"), canShow: false))
    }

    /// The whole way through WebKit. This is the test that fails if an update of WebKit closes
    /// the way Brauser gets at a page's downloads (`Tab.webView`, `DownloadCatcher`).
    @Test func aPageCanSaveAFile() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let downloads = Downloads(folder: folder, defaults: nil)
        let tab = Tab(downloads: downloads)
        for try await _ in tab.page.load(html: "<a id=a download='note.txt'>save</a>", baseURL: URL(string: "https://example.com")!) {}

        for count in 1...2 {
            _ = try await tab.page.callJavaScript("""
            const a = document.getElementById('a');
            a.href = URL.createObjectURL(new Blob(['hello'], { type: 'text/plain' }));
            a.click();
            """)
            try await Self.wait { downloads.items.count == count && !downloads.isRunning }
        }
        #expect(downloads.items.map(\.name) == ["note 2.txt", "note.txt"])
        let file = try #require(downloads.items.first?.file)
        #expect(try String(contentsOf: file, encoding: .utf8) == "hello")
        // The page itself is still there, and still works.
        #expect(try await tab.page.callJavaScript("return document.body.innerText") as? String == "save")
    }

    static func folder() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "DownloadTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func wait(_ done: () -> Bool) async throws {
        for _ in 0..<100 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        Issue.record("Took longer than 10 seconds")
    }
}
