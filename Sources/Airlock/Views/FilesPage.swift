import AirlockUI
import MTPKit
import SwiftUI

struct FilesPage: View {
    @Bindable var model: AppModel
    @FocusState private var isFiltering: Bool

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            HStack(spacing: 0) {
                GeometryReader { area in
                    VStack(spacing: 0) {
                        // The device says hello at its top folder, if there is room for more than the list.
                        if model.path.count == 1, !model.showsSearchResults, model.filter.isEmpty, area.size.height > 520 { DeviceHero(model: model, isNarrow: area.size.width < 620) }
                        content.frame(maxWidth: .infinity, maxHeight: .infinity)
                        footer
                    }
                }
                if model.showsMac {
                    Theme.line.frame(width: 1)
                    MacPane(model: model, mac: model.mac).frame(minWidth: 280, idealWidth: 380, maxWidth: 420)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { _ in isFiltering = true }
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            IconButton("chevron.left", t("Back")) { model.goBack() }.disabled(!model.canGoBack)
            IconButton("chevron.right", t("Forward")) { model.goForward() }.disabled(!model.canGoForward)
            Breadcrumbs(model: model).padding(.leading, 4)
            Spacer(minLength: 8)
            SearchField(t("Filter"), text: $model.filter, focus: $isFiltering)
                .frame(width: 168)
                .onSubmit { model.searchEverywhere() }
            Segments(t("View"), $model.viewMode, [(.list, t("List"), "list.bullet"), (.grid, t("Thumbnails"), "square.grid.2x2")]).padding(.horizontal, 4)
            IconButton("folder.badge.plus", t("New folder")) { model.sheet = .newFolder }
            IconButton("rectangle.split.2x1", t("See the Mac alongside"), isOn: model.showsMac) { model.showsMac.toggle() }
            Menu {
                Button(t("Files or folders…")) { model.chooseUpload() }
                Button(t("Contents of a ZIP…")) { model.chooseArchive() }
            } label: { Label(t("Copy here"), systemImage: "arrow.down.to.line") } primaryAction: { model.chooseUpload() }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(.action(.primary))
                .fixedSize()
                .padding(.leading, 6)
        }
        .padding(.horizontal, 12)
        .frame(height: titleBarHeight)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }

    @ViewBuilder private var content: some View {
        if let error = model.loadError {
            EmptyState("exclamationmark.triangle", t("This folder cannot be opened"), detail: error) { Button(t("Try again")) { model.refresh() }.buttonStyle(.action()) }
        } else if model.rows.isEmpty {
            if model.isLoading || model.isSearching {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !model.filter.isEmpty {
                EmptyState("magnifyingglass", model.showsSearchResults ? t("Nothing called “\(model.filter)” on the device") : t("Nothing called “\(model.filter)” in this folder")) {
                    if !model.showsSearchResults { Button(t("Search the whole device")) { model.searchEverywhere() }.buttonStyle(.action(.primary)) }
                }
            } else {
                EmptyState("folder", t("Empty folder"), detail: t("Drop files from the Mac here."))
                    .dropDestination(for: URL.self) { urls, _ in model.upload(urls); return true }
                    .contextMenu { Button(t("New folder")) { model.sheet = .newFolder } }
            }
        } else if model.viewMode == .grid {
            DataGrid(rows: model.rows, selection: $model.selection, title: \.object.name,
                     placeholder: { let kind = FileKind($0.object); return (kind.symbol, kind.tint) },
                     picture: { await model.thumbnail($0) }, actions: actions)
        } else {
            DataTable("device", rows: model.rows, columns: columns, selection: $model.selection, sort: $model.sort, rowHeight: 36, actions: actions)
                .id(model.showsSearchResults)
        }
    }

    private var columns: [DataColumn<Entry>] {
        var columns: [DataColumn<Entry>] = [
            DataColumn("name", t("Name"), width: 320, min: 200, flexible: true) {
                let kind = FileKind($0.object)
                return .symbol(kind.symbol, kind.tint, title: $0.object.name)
            },
        ]
        if model.showsSearchResults { columns.append(DataColumn("place", t("Where"), width: 220, sortable: false, yield: 1) { .text($0.location) }) }
        columns += [
            DataColumn("size", t("Size"), width: 92, trailing: true) { .text($0.object.isFolder ? "" : Format.bytes($0.object.size)) },
            DataColumn("kind", t("Kind"), width: 104, yield: 3) { .text(FileKind($0.object).label) },
            DataColumn("date", t("Modified"), width: 178, yield: 2) { .text(Format.date($0.object.modified)) },
        ]
        return columns
    }

    private var actions: RowActions<Entry> {
        var actions = RowActions<Entry>()
        actions.open = { model.open($0) }
        actions.preview = { model.preview($0) }
        actions.delete = { model.sheet = .delete($0) }
        actions.menu = menu
        actions.drag = { AppDelegate.promises?.promise(for: $0) }
        actions.dropTypes = [.fileURL, DevicePromise.handleType]
        actions.acceptsDrop = { $0.object.isFolder }
        actions.drop = { pasteboard, target in
            let handles = DevicePromise.handles(on: pasteboard)
            if !handles.isEmpty {
                guard let target else { return false }
                model.move(handles, to: target)
                return true
            }
            let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            model.upload(urls, into: target)
            return !urls.isEmpty
        }
        return actions
    }

    private func menu(_ entries: [Entry]) -> [TableMenuItem] {
        guard let first = entries.first else {
            return [TableMenuItem(t("Copy here…"), "square.and.arrow.down") { model.chooseUpload() },
                    TableMenuItem(t("New folder"), "folder.badge.plus") { model.sheet = .newFolder },
                    .separator,
                    TableMenuItem(t("Refresh"), "arrow.clockwise") { model.refresh() }]
        }
        let single = entries.count == 1
        var items = [TableMenuItem(t("Save to Downloads"), "arrow.down.circle") { model.download(entries, to: AppModel.downloads) },
                     TableMenuItem(t("Save to…"), "folder") { model.chooseDownload(entries) }]
        if single, first.object.isFolder {
            items += [.separator,
                      TableMenuItem(model.pins.contains(first.path) ? t("Remove from Places") : t("Add to Places"), "pin") { model.togglePin(first.path) },
                      TableMenuItem(t("Sync with the Mac…"), "arrow.triangle.2.circlepath") { model.sheet = .sync(first) }]
        } else if single {
            items += [TableMenuItem(t("Quick Look"), "eye") { model.preview([first]) }]
        }
        if single, model.showsSearchResults { items.append(TableMenuItem(t("Show in its folder"), "arrow.turn.down.right") { model.open(path: first.parent) }) }
        items.append(.separator)
        if single, model.device?.canRename == true { items.append(TableMenuItem(t("Rename…"), "pencil") { model.sheet = .rename(first) }) }
        items.append(TableMenuItem(t("Delete…"), "trash", destructive: true) { model.sheet = .delete(entries) })
        return items
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if model.isSearching {
                ProgressView().controlSize(.mini)
                Text(t(model.searchedFolders, one: "Searching 1 folder…", many: "Searching \(model.searchedFolders) folders…"))
            } else if model.isLoading, !model.rows.isEmpty {
                ProgressView().controlSize(.mini)
                Text(t("Reading…"))
            }
            Text(summary)
            Spacer()
            if model.showsSearchResults { Button(t("Close search")) { model.filter = "" }.buttonStyle(.plain).foregroundStyle(Theme.accentText) }
        }
        .font(.system(size: 11.5).monospacedDigit())
        .foregroundStyle(Theme.secondary)
        .padding(.horizontal, 14)
        .frame(height: 30)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    private var summary: String {
        let selected = model.selectedEntries
        if selected.isEmpty { return Count.items(model.rows.count) }
        let size = selected.reduce(0) { $0 + $1.object.size }
        return t("\(selected.count) of \(Count.items(model.rows.count))") + (size > 0 ? " · \(Format.bytes(size))" : "")
    }
}

/// The device, big, with what matters about it.
private struct DeviceHero: View {
    let model: AppModel, isNarrow: Bool

    var body: some View {
        let storage = model.storage
        Group {
            HStack(spacing: 26) {
                DeviceArt(kind: .init(model.current), isAwake: true)
                    .frame(height: 112)
                    .shadow(color: .black.opacity(0.4), radius: 16, y: 10)
                    .glow(Theme.glow, radius: 30, 0.45)
                VStack(alignment: .leading, spacing: 5) {
                    Text(model.device?.name ?? "").display(26).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7)
                    if let storage {
                        Text(t("\(Format.bytes(storage.free)) free of \(Format.bytes(storage.capacity))")).font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.secondary)
                        ProgressLine(storage.used, tint: storage.tint, height: 7).frame(maxWidth: 360).padding(.top, 7)
                    }
                }
                Spacer(minLength: 0)
                if !isNarrow {
                    HStack(spacing: 10) {
                        fact("cable.connector", model.cable, t("Cable"))
                        if let battery = model.battery { fact(battery > 60 ? "battery.100" : battery > 25 ? "battery.50" : "battery.25", "\(battery) %", t("Battery")) }
                    }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 22)
        .background {
            ZStack {
                LinearGradient(colors: [Theme.glow.opacity(0.13), .clear], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Theme.glow.opacity(0.20), .clear], center: UnitPoint(x: 0.13, y: 0.35), startRadius: 0, endRadius: 330)
                Blueprint()
            }
        }
        .overlay(alignment: .bottom) { Hazard(Theme.glow.opacity(0.55)).frame(height: 4) }
    }

    private func fact(_ symbol: String, _ value: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(Theme.accentText).frame(height: 17)
            Text(value).display(15).foregroundStyle(Theme.text)
            Text(name).stencil(9.5).foregroundStyle(Theme.secondary)
        }
        .padding(12)
        .frame(width: 100, alignment: .leading)
        .card(isSolid: true)
        .accessibilityElement(children: .combine)
    }
}

struct Breadcrumbs: View {
    let model: AppModel

    /// Deep paths keep the ends and fold the middle into a menu.
    private var visible: [Int] { model.path.count <= 4 ? Array(model.path.indices) : [0, model.path.count - 2, model.path.count - 1] }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(visible, id: \.self) { index in
                if index > 0 { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.tertiary) }
                if index == model.path.count - 2, model.path.count > 4 {
                    Menu {
                        ForEach(Array(model.path.enumerated().dropFirst().dropLast(2)), id: \.offset) { item in Button(item.element.name) { model.open(crumb: item.offset) } }
                    } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(t("Folders in between"))
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.tertiary)
                }
                Crumb(name: model.path[index].name, isLast: index == model.path.count - 1) { model.open(crumb: index) }
            }
        }
        .layoutPriority(-1)
    }

    private struct Crumb: View {
        let name: String, isLast: Bool, action: () -> Void
        @State private var isHovered = false
        var body: some View {
            Button(action: action) {
                Text(name)
                    .font(.system(size: 13, weight: isLast ? .semibold : .regular))
                    .foregroundStyle(isLast ? Theme.text : Theme.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 6)
                    .frame(height: 26)
                    .background(isHovered && !isLast ? Theme.pressed : .clear, in: Plate(6))
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
        }
    }
}

struct MacPane: View {
    let model: AppModel
    @Bindable var mac: MacBrowser

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "laptopcomputer").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                Text(mac.folder.lastPathComponent).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1).help(mac.folder.path)
                Spacer()
                IconButton("arrow.up", t("Parent folder")) { mac.goUp() }
                IconButton("folder", t("Choose another folder")) { mac.choose() }
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .frame(height: 40)
            if let error = mac.error {
                EmptyState("lock", error) { Button(t("Choose another")) { mac.choose() }.buttonStyle(.action()) }
            } else {
                DataTable("mac", rows: mac.rows, columns: columns, selection: $mac.selection, sort: $mac.sort, rowHeight: 36, actions: actions)
            }
            HStack {
                Text(mac.selection.isEmpty ? Count.items(mac.rows.count) : t("\(mac.selection.count) of \(Count.items(mac.rows.count))"))
                Spacer()
                if !mac.selection.isEmpty {
                    Button(t("Copy to the device")) { model.upload(Array(mac.selection)) }.buttonStyle(.plain).foregroundStyle(Theme.accentText).fontWeight(.medium)
                }
            }
            .font(.system(size: 11.5).monospacedDigit())
            .foregroundStyle(Theme.secondary)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .overlay(alignment: .top) { Theme.line.frame(height: 1) }
        }
        .onAppear { mac.start() }
    }

    private var columns: [DataColumn<MacFile>] {
        [DataColumn("name", t("Name"), width: 210, min: 100, flexible: true) {
            let kind = $0.isFolder ? FileKind.folder : FileKind.of($0.name)
            return .symbol(kind.symbol, kind.tint, title: $0.name)
        },
        DataColumn("size", t("Size"), width: 86, trailing: true) { .text($0.isFolder ? "" : Format.bytes($0.size)) }]
    }

    private var actions: RowActions<MacFile> {
        var actions = RowActions<MacFile>()
        actions.open = { if $0.isFolder { mac.open($0.url) } else { NSWorkspace.shared.open($0.url) } }
        actions.preview = { model.previewURL = $0.first?.url }
        actions.menu = { files in
            files.isEmpty ? [] : [TableMenuItem(t("Copy to the device"), "arrow.up.circle") { model.upload(files.map(\.url)) },
                                  TableMenuItem(t("Show in the Finder"), "magnifyingglass") { NSWorkspace.shared.activateFileViewerSelecting(files.map(\.url)) }]
        }
        actions.drag = { $0.url as NSURL }
        actions.dropTypes = [DevicePromise.handleType]
        actions.acceptsDrop = { $0.isFolder }
        actions.drop = { pasteboard, target in
            let handles = Set(DevicePromise.handles(on: pasteboard))
            model.download(model.rows.filter { handles.contains($0.id) }, to: target?.url ?? mac.folder)
            return !handles.isEmpty
        }
        return actions
    }
}

extension Notification.Name { static let focusSearch = Notification.Name("focusSearch") }
