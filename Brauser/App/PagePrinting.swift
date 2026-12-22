import AppKit
import UniformTypeIdentifiers
import WebKit

/// Paper, PDF and files: the things a page needs the Mac's own panels for.
extension AppModel {
    func printPage() {
        guard let page = browser.active.webView else { return }
        Self.printPage(page)
    }

    static func printPage(_ page: WKWebView) {
        guard let window = page.window else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.isVerticallyCentered = false
        let printing = page.printOperation(with: info)
        // Without a size the preview stays empty.
        printing.view?.frame = page.bounds
        printing.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    func exportPDF() {
        let tab = browser.active
        guard let page = tab.webView, let window = page.window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = tab.displayTitle.replacing(/[\/:]/, with: "-")
        panel.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .OK, let file = panel.url else { return }
            Task {
                do {
                    try await page.pdf().write(to: file, options: .atomic)
                    self?.show("PDF saved")
                } catch {
                    self?.show("The PDF couldn't be saved")
                }
            }
        }
    }

    func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.html, .pdf, .image, .plainText, .json, .svg, .xml]
        panel.allowsMultipleSelection = true
        panel.begin { [weak self] answer in
            guard answer == .OK else { return }
            for file in panel.urls { self?.open(file, inNewTab: true) }
        }
    }
}
