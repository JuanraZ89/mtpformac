import MTPforMacUI
import MTPKit
import QuickLook
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model).frame(width: 236)
            ZStack(alignment: .bottom) {
                Group {
                    switch model.page {
                    case .overview, .files:
                        if model.connection != .ready { ConnectionPage(model: model).transition(.opacity) } else if model.page == .files { FilesPage(model: model) } else { OverviewPage(model: model).transition(.opacity) }
                    case .transfers: TransfersPage(model: model)
                    case .settings: SettingsPage(model: model)
                    }
                }
                .padding(.bottom, dock == nil ? 0 : TransferDock.height)
                if let dock { TransferDock(model: model, item: dock).transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
            .animation(.easeInOut(duration: 0.55), value: model.connection == .ready)
            .animation(Theme.spring, value: dock?.id)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .panel()
            .padding([.top, .trailing, .bottom], 8)
        }
        .background { Backdrop(energy: energy) }
        .ignoresSafeArea(.container, edges: .top)
        .toast($model.toast)
        .tint(Theme.accentFill)
        .sheet(item: $model.sheet) { SheetView(model: model, sheet: $0).tint(Theme.accentFill) }
        .quickLookPreview($model.previewURL)
    }

    /// Two pages already say how the copy goes.
    private var dock: Transfer? { [.transfers, .overview].contains(model.page) ? nil : model.transfers.active }
    private var energy: Double { model.transfers.active?.state == .running ? 1 : 0 }
}

struct Sidebar: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: titleBarHeight - 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    SidebarRow(DeviceArt.Kind(model.shown).symbol, t("Overview"), isSelected: isHome) { model.page = .overview }.padding(.bottom, 10)
                    if model.connection == .ready {
                        ForEach(model.storages) { storage in
                            SidebarRow("internaldrive", storage.name, isSelected: model.page == .files && model.path.count == 1 && model.storage?.id == storage.id) { model.open(storage) } trailing: {
                                if storage.capacity > 0 { Text(Format.percent(storage.used)).foregroundStyle(storage.used > 0.85 ? storage.tint : Theme.tertiary) }
                            }
                            .help(t("\(Format.bytes(storage.free)) free of \(Format.bytes(storage.capacity))"))
                        }
                        if !model.shortcuts.isEmpty || !model.pins.isEmpty {
                            SidebarLabel(t("Places"))
                            ForEach(model.shortcuts + model.pinnedShortcuts) { shortcut in
                                SidebarRow(shortcut.symbol, shortcut.title, isSelected: model.page == .files && !model.showsSearchResults && model.pathNames == shortcut.path) {
                                    model.open(path: shortcut.path)
                                }
                                .help("/" + shortcut.path.joined(separator: "/"))
                                .contextMenu { if shortcut.isPinned { Button(t("Remove from Places")) { model.togglePin(shortcut.path) } } }
                            }
                        }
                        if !model.pairs.isEmpty {
                            SidebarLabel(t("Synced"))
                            ForEach(model.pairs) { pair in
                                SidebarRow(pair.direction == .toMac ? "arrow.down.to.line" : "arrow.up.to.line", pair.name) { model.compare(pair) }
                                    .help("/\(pair.devicePath.joined(separator: "/")) \(pair.direction == .toMac ? "→" : "←") \(pair.macPath)")
                                    .contextMenu {
                                        Button(t("Compare and copy")) { model.compare(pair) }
                                        Button(t("Stop syncing")) { model.removePair(pair) }
                                    }
                            }
                        }
                    } else if model.detected.count > 1 {
                        SidebarLabel(t("Plugged in"))
                        ForEach(model.detected) { device in SidebarRow("cable.connector", device.name) { model.connect(device, forcing: true) } }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
            DeviceCard(model: model).padding(.horizontal, 10)
            VStack(spacing: 2) {
                UpdateRow()
                SidebarRow("arrow.up.arrow.down", t("Transfers"), isSelected: model.page == .transfers) { model.page = .transfers } trailing: {
                    if model.transfers.unfinishedCount > 0 { Text(Format.count(model.transfers.unfinishedCount)) }
                }
                SidebarRow("gearshape", t("Settings"), isSelected: model.page == .settings) { model.page = .settings }
            }
            .padding(10)
        }
    }

    private var isHome: Bool { model.page == .overview || model.page == .files && model.connection != .ready }
}

/// The device, always in sight, with the speed over it while something is copied.
private struct DeviceCard: View {
    let model: AppModel

    var body: some View {
        let active = model.transfers.active
        VStack(alignment: .leading, spacing: 9) {
            if let active {
                Sparkline(active.speeds.suffix(90)).frame(height: 34)
                HStack(spacing: 5) {
                    Image(systemName: active.isUpload ? "arrow.up" : "arrow.down").font(.system(size: 10, weight: .bold)).foregroundStyle(active.tint)
                    Text(Format.speed(active.speed)).foregroundStyle(Theme.text)
                    Spacer(minLength: 4)
                    Text(Format.percent(active.progress.fraction)).foregroundStyle(Theme.secondary)
                }
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .contentShape(.rect)
                .onTapGesture { model.page = .transfers }
            }
            HStack(spacing: 9) {
                Circle().fill(light).frame(width: 7, height: 7).glow(light, radius: 5, 0.9)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.device?.name ?? model.shown?.name ?? t("No device")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if model.device != nil { IconButton("eject.fill", t("Let go of the device")) { model.disconnect() } }
            }
            .frame(minHeight: 34)
        }
        .padding(.leading, 12)
        .padding(.trailing, active == nil ? 6 : 12)
        .padding(.vertical, 9)
        .card()
        .animation(Theme.ease, value: active?.id)
        .contextMenu {
            ForEach(model.detected.filter { $0.id != model.current?.id }) { device in Button(t("Use \(device.name)")) { model.connect(device, forcing: true) } }
        }
    }

    private var light: Color {
        switch model.connection {
        case .none: Theme.tertiary
        case .connecting, .locked: Theme.warning
        case .ready: Theme.success
        case .inUse, .failed: Theme.danger
        }
    }

    private var detail: String {
        switch model.connection {
        case .none: return model.detected.isEmpty ? t("Waiting for USB") : t("Not connected")
        case .connecting: return t("Connecting…")
        case .locked: return t("Locked")
        case .inUse: return t("In use")
        case .failed: return t("Not connected")
        case .ready: return t("Connected") + " · " + model.cable
        }
    }
}

extension AppModel {
    var cable: String {
        let speed = device?.linkSpeed ?? 0
        return speed >= 5000 ? "USB 3" : speed > 0 ? "USB 2" : "USB"
    }
}

extension Storage {
    var used: Double { capacity > 0 ? Double(capacity - min(free, capacity)) / Double(capacity) : 0 }
    var tint: Color { used > 0.95 ? Theme.danger : used > 0.85 ? Theme.warning : Theme.glow }
}

/// Before there is a device: its outline over the cable, and how to begin. Then the device itself, while it answers.
struct ConnectionPage: View {
    let model: AppModel

    var body: some View {
        ZStack(alignment: .bottom) {
            NightSky(center: UnitPoint(x: 0.56, y: 0.34))
            GeometryReader { area in
                // Over the words, whatever is left.
                let sky = 1 - (isWaiting ? 250 : 180 + bottom(area.size)) / area.size.height
                DeviceScene(kind: isWaiting ? nil : DeviceArt.Kind(model.shown), isAwake: false, isAlarmed: look.isAlarmed, center: UnitPoint(x: 0.565, y: sky * 0.40), size: sky * 0.57, floor: sky - 0.09)
                    .animation(.easeInOut(duration: 0.7), value: isWaiting)
            }
            GeometryReader { area in words.padding(.bottom, bottom(area.size)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom) }
        }
        .environment(\.colorScheme, .dark)
    }

    private func bottom(_ area: CGSize) -> CGFloat { isWaiting ? 30 : area.height * 0.11 }

    private var words: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Text(look.title).display(24).foregroundStyle(Theme.text).multilineTextAlignment(.center)
                if let detail = look.detail { Text(detail).font(.system(size: 13.5)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).frame(maxWidth: 440) }
            }
            .contentTransition(.opacity)
            Group {
                switch model.connection {
                case .none where !model.detected.isEmpty: Button(t("Connect")) { model.retry() }.buttonStyle(.action(.primary, large: true))
                case .none, .ready: steps
                case .connecting: EmptyView()
                case .locked: ProgressView().controlSize(.small)
                case .inUse(let owner): Button(isSystem(owner) ? t("Free it and connect") : t("Try again")) { model.retry() }.buttonStyle(.action(.primary, large: true))
                case .failed: Button(t("Try again")) { model.retry() }.buttonStyle(.action(.primary, large: true))
                }
            }
            .padding(.top, 22)
        }
        .padding(.horizontal, 28)
    }

    private var isWaiting: Bool { model.connection == .none && model.detected.isEmpty }

    private var look: (title: String, detail: String?, isAlarmed: Bool) {
        switch model.connection {
        case .none: (model.detected.first?.name ?? t("Plug in a phone or a console"), nil, false)
        case .ready: (model.device?.name ?? "", nil, false)
        case .connecting(let name): (t("Connecting \(name)…"), nil, false)
        case .locked: (t("Unlock the device"), t("If it already is, tap its USB notification and choose “File transfer”."), false)
        case .inUse(let owner): (isSystem(owner) ? t("macOS is using the device") : t("\(owner) is using the device"), isSystem(owner) ? t("Its camera importer took it first. MTP for Mac can ask it to let go.") : t("Close that program and try again."), true)
        case .failed(let message): (t("It has not been possible to connect"), message, true)
        }
    }

    private func isSystem(_ owner: String) -> Bool { owner.contains("camera") || owner == "icdd" }

    private var steps: some View {
        VStack(spacing: 18) {
            HStack(alignment: .top, spacing: 12) {
                step(0, "smartphone", "Android", t("Unlock it, tap the USB notification and choose “File transfer”."))
                step(1, "gamecontroller.fill", "Switch", t("Open the program that works as an MTP server on the console."))
                step(2, "cable.connector", t("Cable"), t("It has to carry data. The ones that only charge are no use."))
            }
            .frame(maxWidth: 740)
            .fixedSize(horizontal: false, vertical: true)
            Button(t("Try it without a device")) { model.showDemo() }.buttonStyle(.action())
        }
    }

    private func step(_ place: Int, _ symbol: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.accentText).glow(Theme.glow, radius: 7).frame(width: 20)
                Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text)
            }
            Text(detail).font(.system(size: 12.5)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card(isSolid: true)
        .arrives(place + 2)
    }
}
