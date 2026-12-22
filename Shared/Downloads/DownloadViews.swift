import QuickLook
import SwiftUI

/// Above the input for a moment when a download starts, finishes or fails. Click it for the list.
struct DownloadPill: View {
    let item: DownloadItem
    let model: AppModel
    @State private var preview: URL?

    var body: some View {
        HStack(spacing: 10) {
            Button { model.perform(.downloads) } label: {
                HStack(spacing: 9) {
                    DownloadIcon(item: item)
                    Text(item.name)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 240)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .contentShape(.rect)
            }
            if item.state == .finished {
                Button("Open") { item.open(preview: $preview) }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.blue)
            } else if case .failed = item.state {
                Text("Failed").font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .focusable(false)
        .padding(.horizontal, 14)
        .frame(height: 34)
        .quickLookPreview($preview)
    }
}

/// The list of downloads, in the glass card above the input.
struct DownloadsList: View {
    let model: AppModel
    @State private var preview: URL?

    var body: some View {
        let downloads = Downloads.shared
        if downloads.items.isEmpty {
            Text("Nothing downloaded yet.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        } else {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(downloads.items) { item in
                        DownloadRow(item: item, model: model, preview: $preview)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: min(CGFloat(downloads.items.count) * 48, 264))
        }
        HStack {
            if downloads.items.contains(where: { $0.state != .running }) {
                Button("Clear List") { downloads.clear() }
            }
            #if os(macOS)
            Button("Open Folder") { NSWorkspace.shared.open(downloads.folder) }
            #endif
            Spacer()
            Button("Done") { model.dismissCard() }
        }
        .buttonStyle(.glass)
        .quickLookPreview($preview)
    }
}

/// One line: click it to open the file; the button at its end stops, retries, or shows the file.
private struct DownloadRow: View {
    let item: DownloadItem
    let model: AppModel
    @Binding var preview: URL?

    var body: some View {
        HStack(spacing: 6) {
            Button { item.open(preview: $preview) } label: {
                HStack(spacing: 11) {
                    DownloadIcon(item: item)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(item.detail)
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 46)
                .contentShape(.rect)
            }
            // Not `disabled`, which would grey out a download that is going fine.
            .allowsHitTesting(item.state == .finished)
            action
        }
        .buttonStyle(.plain)
        .focusable(false)
        .contextMenu {
            if item.state != .running {
                Button("Remove from List") { Downloads.shared.remove(item) }
            }
        }
    }

    @ViewBuilder
    private var action: some View {
        switch item.state {
        case .running:
            button("Stop", "xmark") { Downloads.shared.cancel(item) }
        case .failed:
            if item.canRetry {
                button("Try Again", "arrow.clockwise") {
                    Downloads.shared.retry(item, in: model.browser.active.webView ?? PageWebView(frame: .zero, configuration: PageSetup.configuration()))
                }
            }
        case .finished:
            if let file = item.file {
                #if os(macOS)
                button("Show in Finder", "magnifyingglass") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                #else
                ShareLink(item: file) { icon("square.and.arrow.up") }
                    .accessibilityLabel("Share")
                #endif
            }
        }
    }

    private func button(_ title: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { icon(name) }
            .help(title)
            .accessibilityLabel(title)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 12, weight: .semibold))
            .frame(width: 30, height: 30)
            .background(.primary.opacity(0.07), in: .circle)
            .contentShape(.circle)
    }
}

/// A ring that fills while it downloads, then a check mark or a warning.
private struct DownloadIcon: View {
    let item: DownloadItem

    var body: some View {
        Group {
            switch item.state {
            case .running:
                if let fraction = item.fraction {
                    ZStack {
                        Circle().stroke(.primary.opacity(0.14), lineWidth: 2.5)
                        Circle().trim(from: 0, to: max(fraction, 0.03))
                            .stroke(.blue, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.25), value: fraction)
                    }
                    .padding(1)
                    .accessibilityLabel("\(Int(fraction * 100)) percent")
                } else {
                    ProgressView().controlSize(.small)
                }
            case .finished:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
        .font(.system(size: 15, weight: .medium))
        .frame(width: 18, height: 18)
    }
}

private extension DownloadItem {
    /// Opens the file in its app on the Mac, and in a preview on the iPhone.
    func open(preview: Binding<URL?>) {
        guard let file else { return }
        #if os(macOS)
        NSWorkspace.shared.open(file)
        #else
        preview.wrappedValue = file
        #endif
    }
}
