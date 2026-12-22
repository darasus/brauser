import SwiftUI

/// The open tabs, as a list in a sheet: tap one to go to it, swipe to close it.
struct MobileTabs: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let browser = model.browser
        NavigationStack {
            List {
                ForEach(Array(browser.tabs.enumerated()), id: \.element.id) { index, tab in
                    Button {
                        browser.select(index)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            TabIcon(tab: tab)
                                .frame(width: 22, height: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tab.displayTitle)
                                    .font(.body.weight(index == browser.activeIndex ? .semibold : .regular))
                                    .lineLimit(1)
                                if !tab.host.isEmpty {
                                    Text(tab.host).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                            if tab.pin != nil { Image(systemName: "pin.fill").font(.footnote).foregroundStyle(.secondary) }
                            if index == browser.activeIndex {
                                Image(systemName: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(.tint)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("Close", systemImage: "xmark", role: .destructive) { browser.close(tab) }
                        if tab.pin != nil {
                            Button("Unpin", systemImage: "pin.slash") { browser.unpin(tab) }
                        } else if !tab.isBlank {
                            Button("Pin", systemImage: "pin") { browser.pin(tab) }
                        }
                    }
                }
            }
            .navigationTitle("Tabs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("New Tab", systemImage: "plus") {
                        dismiss()
                        model.newTab()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A tab's site icon; a spinner while it loads.
private struct TabIcon: View {
    let tab: Tab

    var body: some View {
        if tab.isBlank {
            Image(systemName: "sparkles")
        } else if tab.isLoading {
            ProgressView().controlSize(.small)
        } else {
            SiteIcon(url: tab.iconURL)
        }
    }
}

/// Saved passwords and passkeys: the same screen as the Mac's Settings › Passwords.
struct MobilePasswords: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PasswordsSettings()
                .navigationTitle("Passwords")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

/// History and bookmarks, the same lists as on the Mac.
struct MobileLibrary: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var section = LibrarySection.history

    var body: some View {
        NavigationStack {
            LibraryView(model: model, section: $section) { dismiss() }
                .navigationTitle(section.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
        .onAppear { section = model.library ?? .history }
        .onDisappear { model.library = nil }
    }
}
