import SwiftUI

/// The Develop menu, only there in Developer Mode.
struct DevelopMenu: View {
    let model: AppModel?

    var body: some View {
        let tab = model?.browser.active
        let isEmpty = tab?.isBlank ?? true
        Group {
            Button("Web Inspector") { tab.map(Inspector.toggle) }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Button("JavaScript Console") { tab.map(Inspector.showConsole) }
                .keyboardShortcut("j", modifiers: [.command, .option])
            Button("Pick an Element") { tab.map(Inspector.pickElement) }
                .keyboardShortcut("c", modifiers: [.command, .option])
            Divider()
            Button("Reload Ignoring Cache") { tab?.reload(ignoringCache: true) }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Clear This Site's Data") { model?.clearSiteData() }
            Divider()
            Menu("Page Size") { if let tab { DeviceSizes(tab: tab) } }
        }
        .disabled(isEmpty)
        let servers = LocalServers.shared.list
        if !servers.isEmpty {
            Divider()
            ForEach(servers) { server in
                Button("Open localhost:\(String(server.port))") { model?.open(server.url, inNewTab: true) }
            }
        }
    }
}

struct DeviceSizes: View {
    let tab: Tab

    var body: some View {
        Picker("Page Size", selection: Binding(get: { tab.device }, set: { tab.setDevice($0) })) {
            Text("Whole Window").tag(DeviceSize?.none)
            ForEach(DeviceSize.allCases) { device in
                Text("\(device.name) (\(Int(device.size.width)) × \(Int(device.size.height)))").tag(Optional(device))
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }
}

/// Says which device the page is shown as, beside it.
struct DevicePill: View {
    let tab: Tab
    let device: DeviceSize
    let size: CGSize

    var body: some View {
        HStack(spacing: 4) {
            Menu { DeviceSizes(tab: tab) } label: {
                Label("\(device.name)  \(Int(size.width)) × \(Int(size.height))", systemImage: device.icon)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            Button("Whole Window", systemImage: "xmark") { tab.setDevice(nil) }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 22, height: 22)
                .contentShape(.circle)
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 30)
        .foregroundStyle(.white)
        .background(.black.opacity(0.45), in: .capsule)
    }
}

/// The servers running on this computer, on the start page.
struct LocalServerTiles: View {
    let model: AppModel

    var body: some View {
        let servers = LocalServers.shared.list
        HStack(spacing: 10) {
            ForEach(servers.prefix(4)) { server in
                Button { model.go(to: server.url) } label: {
                    HStack(spacing: 9) {
                        PortBadge(url: server.url, size: 13)
                        Text(server.title.isEmpty ? "localhost" : server.title)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                            .frame(maxWidth: 150, alignment: .leading)
                            .fixedSize(horizontal: servers.count < 3, vertical: false)
                    }
                    .padding(.leading, 9)
                    .padding(.trailing, 14)
                    .frame(height: 38)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .background(.black.opacity(0.28), in: .capsule)
                .overlay { Capsule().strokeBorder(DevMode.color.opacity(0.7), lineWidth: 1.5) }
                .transition(.scale(0.9).combined(with: .opacity))
            }
        }
        .frame(height: 38)
        .animation(.snappy(duration: 0.25), value: servers)
        .task { await LocalServers.shared.watch() }
    }
}

/// Settings › Developer.
struct DeveloperSettings: View {
    var body: some View {
        @Bindable var mode = DevMode.shared
        Form {
            Section {
                Toggle(isOn: $mode.isOn) {
                    Text("Developer Mode")
                    Text("For people who build websites.")
                }
            }
            Section("What it adds") {
                Label("Pages on this computer are orange in the address bar and the list of tabs, with their port", systemImage: "paintbrush")
                Label("A Develop menu: Web Inspector, console, picking an element, reloading without the cache", systemImage: "hammer")
                Label("Page sizes of an iPhone and an iPad", systemImage: "iphone")
                Label("The servers running on this Mac, on the start page", systemImage: "server.rack")
                Label("JSON as a tree you can fold", systemImage: "curlybraces")
            }
        }
        .formStyle(.grouped)
        .frame(width: 620, height: 460)
    }
}
