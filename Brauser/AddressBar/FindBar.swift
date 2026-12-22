import SwiftUI

/// The bar while looking for words on the page.
struct FindBar: View {
    let find: PageFind
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "text.magnifyingglass").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary).frame(width: 18)
            TextField("Find on page", text: Binding(get: { find.text }, set: { find.search($0) }))
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .medium))
                .focused($focused)
                .onKeyPress(.return, phases: .down) { press in
                    if press.modifiers.contains(.shift) { find.previous() } else { find.next() }
                    return .handled
                }
                .onKeyPress(.escape) { find.close(); return .handled }
            Text(find.result)
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
                .contentTransition(.numericText())
            HStack(spacing: 0) {
                button("Previous", "chevron.up") { find.previous() }.disabled(find.count == 0)
                button("Next", "chevron.down") { find.next() }.disabled(find.count == 0)
                button("Done", "xmark") { find.close() }
            }
        }
        .padding(.leading, 19)
        .padding(.trailing, 9)
        .onChange(of: find.opened, initial: true) { _, _ in
            focused = true
            // Everything selected, so typing starts a new search.
            DispatchQueue.main.async { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
        }
    }

    private func button(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        BarButton(title, icon, action: action)
    }
}
