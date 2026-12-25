import AirlockUI
import MTPKit
import QuickLook
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model).frame(width: 248)
            ZStack(alignment: .bottom) {
                Group {
                    switch model.page {
                    case .files:
                        if model.connection == .ready { FilesPage(model: model).transition(.opacity) } else {
                            // The camera goes through the door when it opens.
                            ConnectionPage(model: model).transition(.asymmetric(insertion: .opacity, removal: .scale(scale: 1.7).combined(with: .opacity)))
                        }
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

    private var dock: Transfer? { model.page == .transfers ? nil : model.transfers.active }
    private var energy: Double { model.transfers.active?.state == .running ? 1 : model.connection == .ready ? 0.3 : 0 }
}

struct Sidebar: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: titleBarHeight - 8)
            DeviceCard(model: model).padding(.horizontal, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if model.connection == .ready {
                        SidebarLabel(t("Storage"))
                        ForEach(model.storages) { StorageRow(model: model, storage: $0) }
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
}

/// The device, with its screen on when it is connected.
private struct DeviceCard: View {
    let model: AppModel

    private var isReady: Bool { model.connection == .ready }

    var body: some View {
        let kind = DeviceArt.Kind(model.current)
        HStack(spacing: 11) {
            if model.current != nil {
                DeviceArt(kind: kind, isAwake: isReady).frame(height: kind == .phone ? 42 : 27).glow(isReady ? Theme.glow : .clear, radius: 10, 0.5)
            } else {
                Image(systemName: "cable.connector").font(.system(size: 15)).foregroundStyle(Theme.secondary).frame(width: 34, height: 34).background(Theme.pressed, in: Plate(9))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(model.device?.name ?? model.current?.name ?? t("No device")).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(light).frame(width: 7, height: 7).glow(light, radius: 5, 0.9)
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(Theme.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if model.device != nil { IconButton("eject.fill", t("Let go of the device")) { model.disconnect() } }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 62)
        .card(radius: 14, isLit: isReady)
        .animation(Theme.ease, value: isReady)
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
        case .none: return t("Waiting for USB")
        case .connecting: return t("Docking…")
        case .locked: return t("Locked")
        case .inUse: return t("In use")
        case .failed: return t("Not connected")
        case .ready: return t("Docked") + " · " + model.cable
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

private struct StorageRow: View {
    let model: AppModel, storage: Storage
    @State private var isHovered = false

    private var isSelected: Bool { model.page == .files && model.path.count == 1 && model.storage?.id == storage.id }

    var body: some View {
        Button { model.open(storage) } label: {
            HStack(spacing: 11) {
                Ring(storage.used, tint: storage.tint, width: 4) {
                    Image(systemName: "internaldrive.fill").font(.system(size: 10.5)).foregroundStyle(isSelected ? Theme.accentText : Theme.secondary)
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(storage.name).font(.system(size: 13, weight: isSelected ? .semibold : .medium)).foregroundStyle(Theme.text).lineLimit(1)
                    if storage.capacity > 0 {
                        Text(t("\(Format.bytes(storage.free)) free of \(Format.bytes(storage.capacity))")).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background {
                let shape = Plate(10)
                if isSelected { shape.fill(Theme.selection).overlay { shape.strokeBorder(Theme.glow.opacity(0.28)) } } else if isHovered { shape.fill(Theme.hover) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .onHover { isHovered = $0 }
        .animation(Theme.quick, value: isHovered)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The door, shut, and what to do to open it.
struct ConnectionPage: View {
    let model: AppModel

    var body: some View {
        GeometryReader { area in
            let side = min(max(area.size.height * 0.50, 190), 400)
            VStack(spacing: 0) {
                Spacer(minLength: 24)
                Hatch(openness: look.openness, mood: look.mood)
                    .frame(width: side, height: side)
                    .shadow(color: .black.opacity(0.45), radius: 30, y: 16)
                    .animation(.easeInOut(duration: 0.9), value: look.openness)
                VStack(spacing: 8) {
                    Text(look.title).display(24).foregroundStyle(Theme.text).multilineTextAlignment(.center)
                    if let detail = look.detail { Text(detail).font(.system(size: 13.5)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).frame(maxWidth: 440) }
                }
                .padding(.top, 26)
                .contentTransition(.opacity)
                Group {
                    switch model.connection {
                    case .none, .ready: steps
                    case .connecting: EmptyView()
                    case .locked: ProgressView().controlSize(.small)
                    case .inUse(let owner): Button(isSystem(owner) ? t("Free it and connect") : t("Try again")) { model.retry() }.buttonStyle(.action(.primary, large: true))
                    case .failed: Button(t("Try again")) { model.retry() }.buttonStyle(.action(.primary, large: true))
                    }
                }
                .padding(.top, 24)
                Spacer(minLength: 20)
            }
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity)
        }
        .background {
            ZStack {
                RadialGradient(colors: [Theme.glow.opacity(0.13), .clear], center: UnitPoint(x: 0.5, y: 0.32), startRadius: 0, endRadius: 460)
                Blueprint()
            }
        }
    }

    private var look: (openness: Double, mood: Hatch.Mood, title: String, detail: String?) {
        switch model.connection {
        case .none: (0.05, .waiting, t("Plug in a phone or a console"), nil)
        case .ready: (1, .working, model.device?.name ?? "", nil)
        case .connecting(let name): (0.55, .working, t("Docking \(name)…"), nil)
        case .locked: (0.24, .working, t("Unlock the device"), t("If it already is, tap its USB notification and choose “File transfer”."))
        case .inUse(let owner): (0, .alarm, isSystem(owner) ? t("macOS is using the device") : t("\(owner) is using the device"), isSystem(owner) ? t("Its camera importer took it first. Airlock can ask it to let go.") : t("Close that program and try again."))
        case .failed(let message): (0, .alarm, t("It has not been possible to connect"), message)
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
