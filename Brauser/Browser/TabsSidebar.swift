import SwiftUI

/// The list of tabs, down the left side of the window like Dia's. It sits on the window's
/// frame; the page slides over to make room.
struct TabsSidebar: View {
    let model: AppModel
    /// The frame's colour under the list (a site's theme colour), to pick readable text.
    let tint: Color?

    static let defaultWidth = TabsList.defaultWidth
    /// How narrow and how wide the list can be dragged.
    static let widths = TabsList.widths
    /// The page keeps at least this much of the window, enough for the input.
    static let pageMinimum: CGFloat = 660
    /// The width to lay out with.
    let width: CGFloat

    @Environment(\.self) private var environment
    /// Flips once the list is on screen, so its lines rise into place one after another.
    @State private var risen = false

    var body: some View {
        let browser = model.browser
        VStack(alignment: .leading, spacing: 2) {
            SidebarRow(isActive: false) {
                model.newTab()
            } icon: {
                Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
            } title: {
                Text("New Tab")
            }
            .opacity(0.85)
            .rises(risen, order: 0)

            if !browser.pinned.isEmpty {
                PinnedTabs(model: model, width: width - RootView.inset)
                    .padding(.top, 6)
                    .rises(risen, order: 1)
            }

            Rectangle()
                .fill(.primary.opacity(0.14))
                .frame(height: 1)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .rises(risen, order: 1)

            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: TabRow.gap) {
                        ForEach(Array(browser.regular.enumerated()), id: \.element.id) { order, tab in
                            TabRow(model: model, tab: tab)
                                .rises(risen, order: order + 2)
                                .transition(.opacity.combined(with: .scale(0.96, anchor: .leading)))
                                .id(tab.id)
                        }
                    }
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: browser.active.id, initial: true) { _, id in scroll.scrollTo(id) }
            }
        }
        .padding(.leading, RootView.inset)
        .padding(.top, RootView.inset + 2)
        .padding(.bottom, RootView.inset)
        .frame(width: width, alignment: .leading)
        .environment(\.colorScheme, isLight ? .light : .dark)
        .foregroundStyle(.primary)
        .onAppear { risen = true }
    }

    /// A light frame (a site with a pale theme colour) needs dark text.
    private var isLight: Bool {
        guard let tint else { return false }
        let color = tint.resolve(in: environment)
        return 0.2126 * color.linearRed + 0.7152 * color.linearGreen + 0.0722 * color.linearBlue > 0.45
    }
}

/// The list's right edge: drag it to make the list wider or narrower, double-click for the usual width.
struct TabsResizer: View {
    let model: AppModel
    /// The width on screen now (the window can hold it narrower than the saved one).
    let width: CGFloat
    /// The widest the window allows.
    let limit: CGFloat

    @State private var hovered = false
    @State private var startWidth: CGFloat?

    var body: some View {
        Capsule()
            .fill(.gray.opacity(hovered || startWidth != nil ? 0.6 : 0))
            .frame(width: 3)
            .padding(.vertical, 40)
            .frame(width: RootView.inset + 4)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .pointerStyle(.columnResize)
            .onHover { hovered = $0 }
            .gesture(
                // Measured in the window: the handle itself moves as the list changes width.
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = startWidth ?? width
                        startWidth = start
                        model.resizeTabs(to: min(start + drag.translation.width, limit))
                    }
                    .onEnded { _ in
                        startWidth = nil
                        model.resizeTabs(to: model.tabsWidth, save: true)
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.snappy(duration: 0.26)) { model.resizeTabs(to: TabsSidebar.defaultWidth, save: true) }
            }
            .animation(.easeOut(duration: 0.12), value: hovered)
            .accessibilityLabel("Resize the list of tabs")
    }
}

private extension View {
    /// Fades in while moving up a little; later lines start a moment after earlier ones.
    func rises(_ risen: Bool, order: Int) -> some View {
        opacity(risen ? 1 : 0)
            .offset(y: risen ? 0 : 12)
            .animation(.easeOut(duration: 0.24).delay(0.05 + Double(min(order, 9)) * 0.022), value: risen)
    }
}

/// Drags a tab to another place in its part of the list. The tab follows the pointer and the
/// others make room as it passes them.
private struct Reorder: ViewModifier {
    let browser: BrowserModel
    let tab: Tab
    /// How far apart the places are, and how many are side by side.
    let step: CGSize
    var columns = 1

    @State private var start: Int?
    @State private var moved: CGSize = .zero

    func body(content: Content) -> some View {
        let index = browser.tabs.firstIndex { $0.id == tab.id } ?? 0
        content
            .offset(offset(at: index))
            .scaleEffect(start == nil ? 1 : 1.02)
            .shadow(color: .black.opacity(start == nil ? 0 : 0.25), radius: 8, y: 3)
            .zIndex(start == nil ? 0 : 1)
            .simultaneousGesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .global)
                    .onChanged { drag in
                        let from = start ?? index
                        start = from
                        moved = columns == 1 ? CGSize(width: 0, height: drag.translation.height) : drag.translation
                        let right = columns == 1 ? 0 : Int((drag.translation.width / step.width).rounded())
                        let down = Int((drag.translation.height / step.height).rounded())
                        let target = from + right + down * columns
                        if target != index { withAnimation(.snappy(duration: 0.2)) { browser.move(tab, to: target) } }
                    }
                    .onEnded { _ in
                        withAnimation(.snappy(duration: 0.2)) {
                            start = nil
                            moved = .zero
                        }
                    }
            )
    }

    /// Where the pointer took it, less the way the list already moved it.
    private func offset(at index: Int) -> CGSize {
        guard let start else { return .zero }
        let across = index % columns - start % columns, down = index / columns - start / columns
        return CGSize(width: moved.width - CGFloat(across) * step.width, height: moved.height - CGFloat(down) * step.height)
    }
}

/// What a right-click on a tab offers.
private struct TabMenu: View {
    let model: AppModel
    let tab: Tab

    var body: some View {
        let browser = model.browser
        if !tab.isBlank, !model.isPrivate {
            Button(tab.pin == nil ? "Pin Tab" : "Unpin Tab") {
                withAnimation(.snappy(duration: 0.26)) { tab.pin == nil ? browser.pin(tab) : browser.unpin(tab) }
            }
        }
        if tab.isPlayingSound || tab.isMuted { Button(tab.isMuted ? "Unmute Tab" : "Mute Tab") { tab.toggleMute() } }
        if let url = tab.address, !tab.isBlank {
            Button("Copy Link") { Clipboard.copy(url.absoluteString) }
            Button("Duplicate Tab") { browser.open(URLRequest(url: url), inFront: true, from: tab) }
        }
        if tab.pin == nil {
            Button("Move to New Window") { model.moveToWindow(tab) }.disabled(browser.regular.count < 2)
            Divider()
            Button("Close Tab") { withAnimation(.snappy(duration: 0.22)) { browser.close(tab) } }
            Button("Close Other Tabs") { withAnimation(.snappy(duration: 0.22)) { browser.closeAll(except: tab) } }
                .disabled(browser.regular.count < 2)
        } else if !tab.isAsleep {
            Divider()
            Button("Close Page") { browser.close(tab) }
        }
    }
}

/// The pinned tabs: icons only, side by side, always in the same place.
private struct PinnedTabs: View {
    let model: AppModel
    let width: CGFloat
    private static let height: CGFloat = 40
    private static let gap: CGFloat = 6

    var body: some View {
        let browser = model.browser
        let columns = max(3, Int(width / 58))
        let tile = (width - Self.gap * CGFloat(columns - 1)) / CGFloat(columns)
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(tile), spacing: Self.gap), count: columns), alignment: .leading, spacing: Self.gap) {
            ForEach(browser.pinned) { tab in
                PinnedTile(model: model, tab: tab, isActive: tab.id == browser.active.id, height: Self.height)
                    .modifier(Reorder(browser: browser, tab: tab, step: CGSize(width: tile + Self.gap, height: Self.height + Self.gap), columns: columns))
            }
        }
    }
}

private struct PinnedTile: View {
    let model: AppModel
    let tab: Tab
    let isActive: Bool
    let height: CGFloat
    @State private var hovered = false

    var body: some View {
        Button { model.browser.select(tab) } label: {
            TabIcon(tab: tab)
                .frame(width: 18, height: 18)
                .opacity(tab.isAsleep ? 0.65 : 1)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .contentShape(.rect(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusable(false)
        .background(.primary.opacity(isActive ? 0.22 : hovered ? 0.14 : 0.08), in: .rect(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(DevMode.color.opacity(DevMode.shared.marks(tab.address) ? 0.9 : 0), lineWidth: 1.5)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topTrailing) {
            if tab.isPlayingSound || tab.isMuted { SoundButton(tab: tab).scaleEffect(0.8) }
        }
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.12), value: hovered)
        .contextMenu { TabMenu(model: model, tab: tab) }
        .help(tab.displayTitle)
        .accessibilityLabel(tab.displayTitle)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// One tab in the list.
private struct TabRow: View {
    let model: AppModel
    let tab: Tab
    static let height: CGFloat = 34
    static let gap: CGFloat = 2

    var body: some View {
        let browser = model.browser
        SidebarRow(isActive: tab.id == browser.active.id, isLocal: DevMode.shared.marks(tab.address)) {
            browser.select(tab)
        } icon: {
            TabIcon(tab: tab)
        } title: {
            Text(tab.displayTitle)
        } accessory: {
            if DevMode.shared.marks(tab.address) { PortBadge(url: tab.address, size: 10) }
            if tab.isPlayingSound || tab.isMuted { SoundButton(tab: tab) }
        } onClose: {
            withAnimation(.snappy(duration: 0.22)) { browser.close(tab) }
        }
        .contextMenu { TabMenu(model: model, tab: tab) }
        .modifier(Reorder(browser: browser, tab: tab, step: CGSize(width: 1, height: Self.height + Self.gap)))
    }
}

/// Shows that a tab makes sound, and silences it.
private struct SoundButton: View {
    let tab: Tab

    var body: some View {
        Button { tab.toggleMute() } label: {
            Image(systemName: tab.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 20, height: 20)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(tab.isMuted ? "Unmute Tab" : "Mute Tab")
        .accessibilityLabel(tab.isMuted ? "Unmute Tab" : "Mute Tab")
    }
}

/// One line in the list: an icon, a title, and a close button while the pointer is over it.
private struct SidebarRow<Icon: View, Title: View, Accessory: View>: View {
    let isActive: Bool
    /// A page on this computer, in Developer Mode.
    var isLocal = false
    let action: () -> Void
    @ViewBuilder let icon: Icon
    @ViewBuilder let title: Title
    @ViewBuilder var accessory: Accessory
    var onClose: (() -> Void)?

    @State private var hovered = false

    var body: some View {
        // The row is a real button (so VoiceOver and keyboard access work), with the other
        // buttons laid over its end rather than nested inside it.
        Button(action: action) {
            HStack(spacing: 9) {
                icon.frame(width: 16, height: 16)
                title
                    .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                // Keeps the title clear of the buttons at the end.
                HStack(spacing: 2) { trailing }.hidden().accessibilityHidden(true)
            }
            .padding(.leading, 10)
            .padding(.trailing, 7)
            .frame(height: TabRow.height)
            .contentShape(.rect(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusable(false)
        .background(.primary.opacity(isActive ? 0.17 : hovered ? 0.08 : 0), in: .rect(cornerRadius: 9, style: .continuous))
        .background(DevMode.color.opacity(isLocal ? (isActive ? 0.42 : 0.2) : 0), in: .rect(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(DevMode.color.opacity(isLocal ? (isActive ? 0.95 : 0.4) : 0), lineWidth: 1.5)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .trailing) { HStack(spacing: 2) { trailing }.padding(.trailing, 7) }
        .overlay { if let onClose { MiddleClick(action: onClose) } }
        .onHover { hovered = $0 }
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .animation(.easeOut(duration: 0.12), value: hovered)
        .animation(.easeOut(duration: 0.15), value: isActive)
    }

    @ViewBuilder
    private var trailing: some View {
        accessory
        if let onClose, hovered {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 20, height: 20)
                    .background(.primary.opacity(0.1), in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help("Close Tab")
            .accessibilityLabel("Close Tab")
        }
    }
}

private extension SidebarRow where Accessory == EmptyView {
    init(isActive: Bool, action: @escaping () -> Void, @ViewBuilder icon: () -> Icon, @ViewBuilder title: () -> Title) {
        self.init(isActive: isActive, action: action, icon: icon, title: title, accessory: { EmptyView() })
    }
}

/// The mouse's middle button closes a tab, as everywhere. Every other click passes through.
private struct MiddleClick: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.action = action }

    final class Catcher: NSView {
        var action: () -> Void = {}

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent, event.type == .otherMouseDown || event.type == .otherMouseUp, event.buttonNumber == 2 else { return nil }
            return super.hitTest(point)
        }

        override func otherMouseDown(with event: NSEvent) {}
        override func otherMouseUp(with event: NSEvent) { if event.buttonNumber == 2 { action() } }
    }
}

/// A tab's site icon; a spinner while it loads.
private struct TabIcon: View {
    let tab: Tab

    var body: some View {
        if tab.isBlank {
            Image(systemName: "sparkles").font(.system(size: 12, weight: .medium))
        } else if tab.isLoading {
            ProgressView().controlSize(.mini)
        } else {
            SiteIcon(url: tab.iconURL)
        }
    }
}
