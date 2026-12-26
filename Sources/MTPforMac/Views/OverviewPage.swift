import MTPforMacUI
import MTPKit
import SwiftUI

/// The first thing after plugging a device in: what it is, what it is doing, and its latest photos.
struct OverviewPage: View {
    let model: AppModel
    @State private var isTargeted = false

    var body: some View {
        GeometryReader { area in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Hero(model: model, height: min(max(area.size.height * 0.48, 320), 460), column: min(400, area.size.width * 0.42))
                    VStack(alignment: .leading, spacing: 28) {
                        tiles
                        if !model.latest.isEmpty { photos }
                        if model.storages.count > 1 { storages }
                        if !recent.isEmpty {
                            section(t("Transfers")) { ForEach(recent) { TransferCard(model: model, item: $0) } } trailing: { Button(t("See all")) { model.page = .transfers }.buttonStyle(.action(.ghost)) }
                        }
                        if model.latest.isEmpty, !model.shortcuts.isEmpty { places }
                    }
                    .padding(24)
                    .frame(maxWidth: 1120)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .task(id: model.shortcuts) { await model.findLatest() }
        .dropDestination(for: URL.self) { urls, _ in model.uploadToInbox(urls); return true } isTargeted: { isTargeted = $0 }
        .overlay { if isTargeted { DropVeil(place: model.inbox.last ?? model.device?.name ?? "").transition(.opacity) } }
        .animation(Theme.quick, value: isTargeted)
    }

    /// The copy that is going on is already at the top.
    private var recent: [Transfer] { Array(model.transfers.items.filter { !$0.isActive }.prefix(3)) }

    private var tiles: some View {
        HStack(spacing: 12) {
            tile("cable.connector", t("Cable"), model.cable, 0)
            if let battery = model.battery { tile(battery > 60 ? "battery.100" : battery > 25 ? "battery.50" : "battery.25", t("Battery"), "\(battery) %", 1) }
            if let count = model.cameraCount { tile("camera.fill", t("Camera"), Format.count(count), 2) }
            tile("arrow.up.arrow.down", t("Copied"), Format.bytes(model.transfers.copied), 3)
        }
    }

    private func tile(_ symbol: String, _ name: String, _ value: String, _ place: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 12.5)).foregroundStyle(Theme.accentText)
                Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
            }
            Text(value).display(20).monospacedDigit().foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText())
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 14)
        .arrives(place)
        .accessibilityElement(children: .combine)
    }

    private var photos: some View {
        section(t("Latest photos")) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(Array(model.latest.enumerated()), id: \.element.id) { place, entry in PhotoTile(model: model, entry: entry).arrives(place) }
            }
        } trailing: { Button(t("See all")) { model.openCamera() }.buttonStyle(.action(.ghost)) }
    }

    private var storages: some View {
        section(t("Storage")) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12)], spacing: 12) {
                ForEach(model.storages) { storage in
                    PlaceCard(title: storage.name, detail: storage.capacity > 0 ? t("\(Format.bytes(storage.free)) free of \(Format.bytes(storage.capacity))") : nil) { model.open(storage) } icon: {
                        Ring(storage.used, tint: storage.tint, width: 5) { Image(systemName: "internaldrive.fill").font(.system(size: 13)).foregroundStyle(Theme.secondary) }.frame(width: 46, height: 46)
                    }
                }
            }
        }
    }

    private var places: some View {
        section(t("Places")) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
                ForEach(model.shortcuts) { shortcut in
                    PlaceCard(title: shortcut.title, detail: nil) { model.open(path: shortcut.path) } icon: {
                        Image(systemName: shortcut.symbol).font(.system(size: 15)).foregroundStyle(Theme.accentText).frame(width: 34, height: 34).background(Theme.selection, in: .rect(cornerRadius: 9, style: .continuous))
                    }
                }
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View, @ViewBuilder trailing: () -> some View = { EmptyView() }) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).display(16).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                Spacer()
                trailing()
            }
            .frame(minHeight: 28)
            content()
        }
    }
}

private struct PlaceCard<Icon: View>: View {
    let title: String, detail: String?, action: () -> Void
    @ViewBuilder let icon: Icon
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                icon
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    if let detail { Text(detail).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.secondary) }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(12)
            .card(radius: 14, isLit: isHovered)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .onHover { isHovered = $0 }
        .animation(Theme.quick, value: isHovered)
    }
}

/// One of the newest photos. A click opens it.
private struct PhotoTile: View {
    let model: AppModel, entry: Entry
    @State private var image: NSImage?
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button { model.preview([entry]) } label: {
            Theme.hover
                .aspectRatio(4 / 3, contentMode: .fit)
                .overlay {
                    if let image { Image(nsImage: image).resizable().scaledToFill().transition(.opacity) } else {
                        Image(systemName: FileKind(entry.object).symbol).font(.system(size: 18)).foregroundStyle(Theme.tertiary)
                    }
                }
                .clipShape(shape)
                .overlay { shape.strokeBorder(isHovered ? Theme.glow : Theme.line, lineWidth: isHovered ? 2 : 1) }
                .glow(isHovered ? Theme.glow : .clear, radius: 14, 0.5)
                .contentShape(shape)
        }
        .buttonStyle(PressStyle())
        .onHover { isHovered = $0 }
        .animation(Theme.quick, value: isHovered)
        .help(entry.object.name)
        .accessibilityLabel(entry.object.name)
        .contextMenu { Button(t("Save to Downloads")) { model.download([entry], to: AppModel.downloads) } }
        .task {
            let found = await model.thumbnail(entry)
            withAnimation(Theme.quick) { image = found }
        }
    }
}

/// The device over its cable of light, and beside it what matters: the room it has, or how the copy is going.
private struct Hero: View {
    let model: AppModel, height: CGFloat
    /// How wide what is written can be. The cable keeps out of it.
    let column: CGFloat

    var body: some View {
        let kind = DeviceArt.Kind(model.current), active = model.transfers.active, speed = active?.state == .running ? max(active?.speed ?? 0, 1) : 0
        ZStack(alignment: .topLeading) {
            NightSky(center: UnitPoint(x: 0.74, y: 0.5))
            DeviceScene(kind: kind, toMac: active?.isUpload == false ? speed : 0, toDevice: active?.isUpload == true ? speed : 0, center: UnitPoint(x: kind == .phone ? 0.80 : 0.75, y: 0.50), size: 0.68, wall: column + 28)
            // The figures are read over the calm side of the sky.
            LinearGradient(colors: [Color(red: 0.024, green: 0.031, blue: 0.075).opacity(0.80), .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.50, y: 0.5))
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                if let active { copy(active) } else { device }
            }
            .padding(28)
            HStack(spacing: 0) {
                Spacer()
                Button { model.chooseInbox() } label: { Label(t("Copy to the device"), systemImage: "plus") }.buttonStyle(.action(.primary))
            }
            .padding(.horizontal, 14)
            .frame(height: titleBarHeight)
        }
        .frame(height: height)
        .clipped()
        .environment(\.colorScheme, .dark)
        .animation(Theme.ease, value: active?.id)
    }

    @ViewBuilder private var device: some View {
        Text(model.device?.name ?? "").display(46).foregroundStyle(Theme.text).lineLimit(2).minimumScaleFactor(0.5).frame(maxWidth: column, alignment: .leading)
        if let storage = model.storages.first, storage.capacity > 0 {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Format.bytes(storage.free)).display(22).foregroundStyle(Theme.text)
                Text(t("free of \(Format.bytes(storage.capacity))")).font(.system(size: 14)).foregroundStyle(Theme.secondary)
            }
            .monospacedDigit()
            .padding(.top, 16)
            .accessibilityElement(children: .combine)
            ProgressLine(storage.used, tint: storage.tint, height: 6).frame(width: min(320, column)).padding(.top, 12)
        }
    }

    @ViewBuilder private func copy(_ item: Transfer) -> some View {
        HStack(spacing: 6) {
            Image(systemName: item.isUpload ? "arrow.up" : "arrow.down").font(.system(size: 11, weight: .bold)).foregroundStyle(item.tint)
            Text(place(item)).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: column, alignment: .leading)
        BigSpeed(item.speed, size: 58)
        Text(item.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle).frame(maxWidth: column, alignment: .leading).padding(.top, 14)
        Text(item.statusLine).font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.secondary).lineLimit(1).padding(.top, 3)
        HStack(spacing: 10) {
            ProgressLine(item.progress.fraction, tint: item.tint, height: 6)
            TransferButtons(model: model, item: item)
        }
        .frame(width: column)
        .padding(.top, 8)
    }
}

/// What covers the page while something is held over it.
private struct DropVeil: View {
    let place: String
    var body: some View {
        ZStack {
            Theme.backdrop.opacity(0.78)
            VStack(spacing: 14) {
                Image(systemName: "arrow.up").font(.system(size: 30, weight: .semibold)).foregroundStyle(Theme.counter).glow(Theme.counter, radius: 16, 0.9)
                Text(t("Drop it to copy it to \(place)")).display(22).foregroundStyle(Theme.text).multilineTextAlignment(.center)
            }
            .padding(30)
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.counter, lineWidth: 2).glow(Theme.counter, radius: 18, 0.8).padding(6)
        }
        .allowsHitTesting(false)
    }
}
