import SwiftUI

/// The list of tabs, down the left side of the window like Dia's. It sits on the window's
/// frame; the page slides over to make room.
struct TabsSidebar: View {
    let model: AppModel
    /// The frame's colour under the list (a site's theme colour), to pick readable text.
    let tint: Color?

    static let defaultWidth: CGFloat = 236
    /// How narrow and how wide the list can be dragged.
    static let widths: ClosedRange<CGFloat> = 170...460
    /// The page keeps at least this much of the window, enough for the input.
    static let pageMinimum: CGFloat = 620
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

            Rectangle()
                .fill(.primary.opacity(0.14))
                .frame(height: 1)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .rises(risen, order: 1)

            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(browser.tabs.enumerated()), id: \.element.id) { index, tab in
                        SidebarRow(isActive: index == browser.activeIndex) {
                            browser.select(index)
                        } icon: {
                            TabIcon(tab: tab)
                        } title: {
                            Text(tab.displayTitle)
                        } onClose: {
                            withAnimation(.snappy(duration: 0.22)) { browser.close(tab) }
                        }
                        .contextMenu {
                            Button("Close Tab") { browser.close(tab) }
                            Button("Close Other Tabs") { browser.closeAll(except: tab) }
                                .disabled(browser.tabs.count < 2)
                            if let url = tab.page.url {
                                Divider()
                                Button("Copy Link") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                                }
                            }
                        }
                        .rises(risen, order: index + 2)
                        .transition(.opacity.combined(with: .scale(0.96, anchor: .leading)))
                    }
                }
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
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

/// One line in the list: an icon, a title, and a close button while the pointer is over it.
private struct SidebarRow<Icon: View, Title: View>: View {
    let isActive: Bool
    let action: () -> Void
    @ViewBuilder let icon: Icon
    @ViewBuilder let title: Title
    var onClose: (() -> Void)?

    @State private var hovered = false

    var body: some View {
        // The row is a real button (so VoiceOver and keyboard access work), with the close
        // button laid over its end rather than nested inside it.
        Button(action: action) {
            HStack(spacing: 9) {
                icon.frame(width: 16, height: 16)
                title
                    .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.leading, 10)
            .padding(.trailing, onClose != nil && hovered ? 32 : 8)
            .frame(height: 34)
            .contentShape(.rect(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusable(false)
        .background(.primary.opacity(isActive ? 0.17 : hovered ? 0.08 : 0), in: .rect(cornerRadius: 9, style: .continuous))
        .overlay(alignment: .trailing) {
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
                .padding(.trailing, 7)
                .help("Close Tab")
                .transition(.opacity)
            }
        }
        .onHover { hovered = $0 }
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .animation(.easeOut(duration: 0.12), value: hovered)
        .animation(.easeOut(duration: 0.15), value: isActive)
    }
}

/// A tab's site icon; a spinner while it loads.
private struct TabIcon: View {
    let tab: Tab

    var body: some View {
        if tab.isBlank {
            Image(systemName: "sparkles").font(.system(size: 12, weight: .medium))
        } else if tab.page.isLoading {
            ProgressView().controlSize(.mini)
        } else {
            AsyncImage(url: tab.iconURL) { phase in
                if let image = phase.image {
                    image.resizable().interpolation(.high).scaledToFit()
                } else {
                    Image(systemName: "globe").font(.system(size: 13, weight: .medium))
                }
            }
            .clipShape(.rect(cornerRadius: 4, style: .continuous))
        }
    }
}
