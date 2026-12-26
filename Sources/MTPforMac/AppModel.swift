import AppKit
import MTPforMacUI
import MTPKit
import SwiftUI

/// A row of the file list. `location` is only shown in search results.
struct Entry: Identifiable, Equatable {
    var object: MTPObject
    var parent: [String]
    var id: UInt32 { object.id }
    var location: String { "/" + parent.joined(separator: "/") }
    var path: [String] { parent + [object.name] }
}

struct PathNode: Equatable { var name: String; var folder: Folder }

/// A folder of the device that should have the same files as one of the Mac.
struct SyncPair: Codable, Identifiable, Equatable {
    enum Direction: String, Codable { case toMac, toDevice }
    var id = UUID()
    var storage: UInt32
    var devicePath: [String]
    var macPath: String
    var direction: Direction
    var name: String { devicePath.last ?? t("Storage") }
}

enum SettingKey {
    static let conflicts = "conflicts", verify = "verify", takeOver = "takeOverFromSystem", showsMac = "showsMac", viewMode = "viewMode", showsHidden = "showsHidden"
    static let assistant = "assistant", assistantAsks = "assistantAsksToDelete"
}

@MainActor @Observable final class AppModel {
    enum Connection: Equatable { case none, connecting(String), locked, ready, inUse(String), failed(String) }
    enum Page { case overview, files, transfers, settings }
    enum ViewMode: String { case list, grid }

    enum Sheet: Identifiable {
        case update, newFolder, rename(Entry), delete([Entry]), assistantDelete(DeletionRequest), conflicts(Transfer), sync(Entry), syncPreview(SyncPair, TransferPlan)
        var id: String {
            switch self {
            case .update: "update"
            case .newFolder: "new"
            case .rename: "rename"
            case .delete: "delete"
            case .assistantDelete: "assistantDelete"
            case .conflicts: "conflicts"
            case .sync: "sync"
            case .syncPreview: "preview"
            }
        }
    }

    // Connection
    private(set) var connection = Connection.none
    private(set) var detected: [DetectedDevice] = []
    private(set) var current: DetectedDevice?
    private(set) var device: MTPDevice?
    private(set) var storages: [Storage] = []
    private(set) var battery: Int?
    /// The newest photos, and how many things the camera folder has.
    private(set) var latest: [Entry] = []
    private(set) var cameraCount: Int?

    // Browsing
    private(set) var path: [PathNode] = []
    private(set) var rows: [Entry] = []
    private(set) var isLoading = false
    private(set) var loadError: String?
    private(set) var shortcuts: [Shortcut] = []
    private(set) var isSearching = false
    private(set) var searchedFolders = 0
    var showsSearchResults = false
    var selection: Set<UInt32> = []
    var filter = "" { didSet { if filter != oldValue { filterChanged() } } }
    var sort = TableSort("name") { didSet { if sort != oldValue { arrange() } } }
    var viewMode = ViewMode(rawValue: UserDefaults.standard.string(forKey: SettingKey.viewMode) ?? "") ?? .list {
        didSet { Self.keep(viewMode.rawValue, SettingKey.viewMode) }
    }
    var showsMac = UserDefaults.standard.bool(forKey: SettingKey.showsMac) { didSet { Self.keep(showsMac, SettingKey.showsMac) } }
    var showsHidden = UserDefaults.standard.bool(forKey: SettingKey.showsHidden) {
        didSet { Self.keep(showsHidden, SettingKey.showsHidden); arrange() }
    }

    /// Pictures of the design leave no trace.
    private static func keep(_ value: Any, _ key: String) { if Snapshot.output == nil { UserDefaults.standard.set(value, forKey: key) } }

    var page = Page.overview
    var sheet: Sheet?
    var toast: Toast?
    var previewURL: URL?
    private(set) var pins: [[String]] = []
    private(set) var pairs: [SyncPair] = []

    let mac = MacBrowser()
    @ObservationIgnored private(set) lazy var transfers = TransferQueue(model: self)

    struct Shortcut: Identifiable, Equatable {
        var symbol: String, title: String, path: [String]
        var isPinned = false
        var id: String { path.joined(separator: "/") }
    }

    @ObservationIgnored private var entries: [Entry] = []
    @ObservationIgnored private var listings: [Folder: [MTPObject]] = [:]
    @ObservationIgnored private var back: [[PathNode]] = []
    @ObservationIgnored private var forward: [[PathNode]] = []
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var connecting: Task<Void, Never>?
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var presence = Presence()
    @ObservationIgnored private var isConnecting = false
    @ObservationIgnored private var attempt = 0
    /// How long the last folder took to read, in seconds.
    @ObservationIgnored private var listingTime = 0.0
    @ObservationIgnored private var searching: Task<Void, Never>?
    @ObservationIgnored private let thumbnails = NSCache<NSString, NSImage>()
    private(set) var canGoBack = false
    private(set) var canGoForward = false

    /// The one that is connected, or the one that could be.
    var shown: DetectedDevice? { current ?? detected.first }
    var storage: Storage? { path.first.flatMap { node in storages.first { $0.id == node.folder.storage } } }
    var deviceKey: String { current.map { $0.serial.isEmpty ? $0.name : $0.serial } ?? "" }
    var selectedEntries: [Entry] { rows.filter { selection.contains($0.id) } }
    var pathNames: [String] { path.dropFirst().map(\.name) }

    // MARK: Connection

    func start(simulating root: URL?) {
        if let root {
            detected = [.simulated(root: root)]
            connect(detected[0])
            return
        }
        Discovery.monitor { [weak self] in MainActor.assumeIsolated { self?.lookAround() } }
        lookAround()
        // Some devices say that they speak MTP a moment after being plugged in, and nobody tells when one that did not answer is ready.
        watching = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2), tolerance: .seconds(1))
                guard let self else { return }
                if connection != .ready { lookAround() }
            }
        }
    }

    /// Somebody came back to the window, or the Mac woke up.
    func cameBack() {
        guard watching != nil else { return }
        if connection == .ready {
            // Reading a folder with thousands of files again would make everything else wait.
            if listingTime < 1.5 { refreshQuietly() }
        } else {
            presence.hurry()
            lookAround()
        }
    }

    func showDemo() {
        do {
            let root = try DemoContent.make()
            forget()
            presence.letGo(Discovery.devices().map(\.id))
            detected = [.simulated(root: root, isShowcase: true)]
            connect(detected[0])
        } catch { toast = Toast(error.localizedDescription, isError: true) }
    }

    /// Only for the pictures of the design.
    func pretend(_ state: Connection, _ devices: [DetectedDevice] = []) { (connection, detected) = (state, devices) }

    /// Looks at what is plugged in, and connects or lets go as needed.
    private func lookAround() {
        let found = Discovery.devices()
        let link: Presence.Link = switch connection {
        case _ where isConnecting: .busy
        case .none: .idle
        case .connecting, .locked, .ready: .busy
        case .inUse: .inUse
        case .failed: .failed
        }
        let action = presence.next(found: found, current: current, link: link, takesOver: UserDefaults.standard.bool(forKey: SettingKey.takeOver))
        if current?.isSimulated != true || action != .stay, detected != found { detected = found }
        switch action {
        case .stay: break
        case .forget: forget()
        case .connect(let target, let quietly): connect(target, quietly: quietly)
        }
    }

    /// Quietly means that nobody asked: what is on screen stays until it works.
    func connect(_ target: DetectedDevice, forcing: Bool = false, quietly: Bool = false) {
        connecting?.cancel()
        teardown()
        presence.choose(target.id)
        current = target
        if !quietly { connection = .connecting(target.name) }
        isConnecting = true
        attempt += 1
        let mine = attempt
        connecting = Task {
            defer { if mine == attempt { isConnecting = false } }
            do {
                if let owner = target.owner, target.isHeldBySystem, !forcing, !UserDefaults.standard.bool(forKey: SettingKey.takeOver) {
                    throw MTPError.inUse(by: owner)
                }
                let device = try await Discovery.connect(target)
                guard !Task.isCancelled else { return device.disconnect() }
                self.device = device
                var storages = try await device.storages()
                while storages.isEmpty {
                    connection = .locked
                    try await Task.sleep(for: .seconds(1.5))
                    storages = try await device.storages()
                }
                guard !Task.isCancelled else { return }
                self.storages = storages
                pins = Self.load([[String]].self, "pins.\(deviceKey)") ?? []
                pairs = Self.load([SyncPair].self, "pairs.\(deviceKey)") ?? []
                connection = .ready
                isConnecting = false
                presence.connected()
                device.observeChanges { [weak self] in Task { @MainActor in self?.deviceChangedByItself() } }
                show([PathNode(name: storages[0].name, folder: storages[0].root)])
                if page == .files { page = .overview }
                transfers.deviceReturned()
                battery = await device.batteryLevel()
                await findShortcuts()
            } catch is CancellationError {
            } catch let error as MTPError {
                if error == .cancelled || Task.isCancelled { return }
                if case .inUse(let owner) = error { couldNotConnect(.inUse(owner ?? t("Another program"))) } else { couldNotConnect(.failed(error.localizedDescription)) }
            } catch { couldNotConnect(.failed(error.localizedDescription)) }
        }
    }

    private func couldNotConnect(_ state: Connection) {
        presence.failed()
        device?.disconnect()
        device = nil
        if connection != state { connection = state }
    }

    /// Somebody wants it now.
    func retry() {
        let found = Discovery.devices()
        if detected != found { detected = found }
        if let target = found.first(where: { $0.id == current?.id }) ?? found.first { connect(target, forcing: true) } else { forget() }
    }

    /// Lets go of the device, so it can be unplugged or used by another program. It does not come back until somebody asks.
    func disconnect() {
        if let current { if current.isSimulated { detected = [] } else { presence.letGo([current.id]) } }
        forget()
    }

    private func forget() {
        connecting?.cancel()
        attempt += 1
        isConnecting = false
        teardown()
        current = nil
        connection = .none
    }

    private func teardown() {
        transfers.deviceLeft()
        loading?.cancel()
        searching?.cancel()
        device?.disconnect()
        device = nil
        storages = []
        battery = nil
        latest = []
        cameraCount = nil
        path = []
        entries = []
        rows = []
        listings = [:]
        shortcuts = []
        pins = []
        pairs = []
        back = []
        forward = []
        updateHistoryFlags()
        selection = []
        filter = ""
        isLoading = false
        thumbnails.removeAllObjects()
    }

    /// Any failure that means the cable is gone ends here.
    func report(_ error: Error) {
        guard let error = error as? MTPError ?? (error is CancellationError ? .cancelled : nil) else {
            toast = Toast(error.localizedDescription, isError: true)
            return
        }
        if error == .cancelled { return }
        toast = Toast(error.localizedDescription, isError: true)
        if error.endsConnection, connection == .ready {
            // If the console only restarted its USB side, the next look around finds it again.
            forget()
        }
    }

    @ObservationIgnored private var pendingRefresh: Task<Void, Never>?
    private func deviceChangedByItself() {
        guard !transfers.isBusy else { return }   // our own copies also raise these events
        pendingRefresh?.cancel()
        pendingRefresh = Task {
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            refreshQuietly()
        }
    }

    // MARK: Moving around

    func open(_ storage: Storage) { go(to: [PathNode(name: storage.name, folder: storage.root)]) }

    func open(_ entry: Entry) {
        guard entry.object.isFolder else { preview([entry]); return }
        if showsSearchResults { open(path: entry.path) } else { go(to: path + [PathNode(name: entry.object.name, folder: entry.object.folder)]) }
    }

    func open(crumb index: Int) { if index < path.count - 1 { go(to: Array(path[...index])) } }
    func goUp() { if path.count > 1 { go(to: path.dropLast()) } }

    func goBack() {
        guard let target = back.popLast() else { return }
        forward.append(path)
        show(target)
    }

    func goForward() {
        guard let target = forward.popLast() else { return }
        back.append(path)
        show(target)
    }

    func open(path names: [String]) {
        guard let root = path.first ?? storages.first.map({ PathNode(name: $0.name, folder: $0.root) }) else { return }
        Task {
            do { go(to: try await resolve(names, from: root)) } catch { report(error) }
        }
    }

    private func resolve(_ names: [String], from root: PathNode) async throws -> [PathNode] {
        var nodes = [root]
        for name in names {
            guard let match = try await listing(nodes.last!.folder).first(where: { $0.isFolder && $0.name.lowercased() == name.lowercased() }) else {
                throw MTPError.local(t("The folder “\(name)” is no longer on the device."))
            }
            nodes.append(PathNode(name: match.name, folder: match.folder))
        }
        return nodes
    }

    func folder(at names: [String], storage id: UInt32) async throws -> Folder {
        guard let storage = storages.first(where: { $0.id == id }) ?? storages.first else { throw MTPError.disconnected }
        return try await resolve(names, from: PathNode(name: storage.name, folder: storage.root)).last!.folder
    }

    private func go(to target: [PathNode]) {
        page = .files
        if !path.isEmpty, path != target { back.append(path); forward = [] }
        show(target)
    }

    private func show(_ target: [PathNode]) {
        let previous = path
        path = target
        updateHistoryFlags()
        showsSearchResults = false
        searching?.cancel()
        isSearching = false
        if !filter.isEmpty { filter = "" }
        selection = []
        load(selecting: previous.count == target.count + 1 ? previous.last?.name : nil)
    }

    private func updateHistoryFlags() {
        canGoBack = !back.isEmpty
        canGoForward = !forward.isEmpty
    }

    func refresh() {
        guard connection == .ready else { return retry() }
        listings = [:]
        if showsSearchResults { searchEverywhere() } else { load() }
        refreshTheRest()
    }

    /// The same without emptying the list or losing the selection, for when nobody asked.
    func refreshQuietly() {
        guard connection == .ready, !transfers.isBusy, !isLoading, !isSearching else { return }
        listings = [:]
        if !showsSearchResults { load(quietly: true) }
        refreshTheRest()
    }

    private func refreshTheRest() {
        Task {
            if let device, let fresh = try? await device.storages(), !fresh.isEmpty, fresh != storages { storages = fresh }
            if page == .overview { await findLatest() }
        }
    }

    private func load(selecting name: String? = nil, quietly: Bool = false) {
        guard let device, let folder = path.last?.folder else { return }
        loading?.cancel()
        loadError = nil
        let parent = pathNames
        if let known = listings[folder] {
            entries = known.map { Entry(object: $0, parent: parent) }
            arrange()
            select(name)
            isLoading = false
            return
        }
        if !quietly {
            entries = []
            arrange()
            isLoading = true
        }
        loading = Task {
            do {
                let start = Date()
                let objects = try await device.list(folder) { partial, _ in
                    Task { @MainActor [weak self] in
                        // Slow devices fill the list little by little.
                        guard let self, isLoading, path.last?.folder == folder, partial.count % 512 == 0 else { return }
                        entries = partial.map { Entry(object: $0, parent: parent) }
                        arrange()
                    }
                }
                guard !Task.isCancelled, path.last?.folder == folder else { return }
                listings[folder] = objects
                listingTime = Date().timeIntervalSince(start)
                isLoading = false
                if quietly, entries.map(\.object) == objects { return }
                entries = objects.map { Entry(object: $0, parent: parent) }
                arrange()
                select(name)
            } catch {
                guard !Task.isCancelled else { return }
                isLoading = false
                if !quietly { loadError = error.localizedDescription }
                if (error as? MTPError)?.endsConnection == true { report(error) }
            }
        }
    }

    private func select(_ name: String?) {
        if let name, let match = rows.first(where: { $0.object.name == name }) { selection = [match.id] }
    }

    func knows(_ folder: Folder) -> Bool { listings[folder] != nil }

    func listing(_ folder: Folder, fresh: Bool = false) async throws -> [MTPObject] {
        if !fresh, let known = listings[folder] { return known }
        guard let device else { throw MTPError.disconnected }
        let objects = try await device.list(folder)
        listings[folder] = objects
        return objects
    }

    /// The device's contents changed under these folders (nil: anywhere).
    func contentsChanged() { refreshQuietly() }

    /// The same, when it did not happen from the window: what was read before is no good even if the window cannot refresh now.
    func changedOutside() {
        listings = [:]
        refreshQuietly()
    }

    // MARK: Order, filter and search

    private func arrange() {
        var visible = entries
        if !showsHidden { visible.removeAll { $0.object.name.hasPrefix(".") } }
        if !filter.isEmpty, !showsSearchResults { visible = visible.filter { $0.object.name.localizedStandardContains(filter) } }
        let ascending = sort.ascending
        func byName(_ a: Entry, _ b: Entry) -> Bool { a.object.name.localizedStandardCompare(b.object.name) == .orderedAscending }
        visible.sort { a, b in
            if a.object.isFolder != b.object.isFolder { return a.object.isFolder }
            switch sort.column {
            case "size" where a.object.size != b.object.size: return (a.object.size < b.object.size) == ascending
            case "date" where a.object.modified != b.object.modified: return ((a.object.modified ?? .distantPast) < (b.object.modified ?? .distantPast)) == ascending
            case "kind":
                let first = FileKind(a.object).label, second = FileKind(b.object).label
                return first == second ? byName(a, b) : (first < second) == ascending
            case "name": return ascending ? byName(a, b) : byName(b, a)
            default: return byName(a, b)
            }
        }
        rows = visible
        selection.formIntersection(visible.map(\.id))
    }

    private func filterChanged() {
        if showsSearchResults, filter.isEmpty {
            showsSearchResults = false
            searching?.cancel()
            isSearching = false
            load()
        } else if !showsSearchResults { arrange() }
    }

    /// Looks for the text in the names of the whole storage. Results appear as they are found.
    func searchEverywhere() {
        guard let root = path.first, !filter.isEmpty else { return }
        let query = filter
        searching?.cancel()
        loading?.cancel()
        showsSearchResults = true
        isSearching = true
        isLoading = false
        searchedFolders = 0
        entries = []
        arrange()
        searching = Task {
            var waiting: [(Folder, [String])] = [(root.folder, [])]
            while let (folder, names) = waiting.popLast(), !Task.isCancelled {
                do {
                    let objects = try await listing(folder)
                    guard !Task.isCancelled else { return }
                    searchedFolders += 1
                    let hits = objects.filter { $0.name.localizedStandardContains(query) }
                    if !hits.isEmpty { entries += hits.map { Entry(object: $0, parent: names) }; arrange() }
                    waiting += objects.filter(\.isFolder).map { ($0.folder, names + [$0.name]) }.reversed()
                } catch {
                    if (error as? MTPError)?.endsConnection == true { report(error); return }
                }
            }
            if !Task.isCancelled { isSearching = false }
        }
    }

    // MARK: Places

    private func findShortcuts() async {
        guard let root = storages.first?.root, let top = try? await listing(root) else { return }
        let names = Dictionary(top.filter(\.isFolder).map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        var found: [Shortcut] = []
        func add(_ symbol: String, _ title: String, _ options: [[String]]) async {
            for path in options {
                guard let first = names[path[0].lowercased()] else { continue }
                var real = [first.name], folder = first.folder, complete = true
                for part in path.dropFirst() {
                    guard let next = try? await listing(folder).first(where: { $0.isFolder && $0.name.lowercased() == part.lowercased() }) else { complete = false; break }
                    real.append(next.name)
                    folder = next.folder
                }
                if complete { found.append(Shortcut(symbol: symbol, title: title, path: real)); return }
            }
        }
        await add("camera", t("Camera"), [["DCIM", "Camera"], ["DCIM"]])
        await add("camera.viewfinder", t("Screenshots"), [["Pictures", "Screenshots"], ["DCIM", "Screenshots"]])
        await add("photo", t("Pictures"), [["Pictures"]])
        await add("arrow.down.circle", t("Downloads"), [["Download"], ["Downloads"]])
        await add("doc", t("Documents"), [["Documents"]])
        await add("music.note", t("Music"), [["Music"]])
        await add("film", t("Videos"), [["Movies"]])
        await add("message", "WhatsApp", [["Android", "media", "com.whatsapp", "WhatsApp", "Media"]])
        await add("gamecontroller", "Homebrew", [["switch"]])
        shortcuts = found
    }

    private var camera: Shortcut? { shortcuts.first { $0.symbol == "camera" } }

    /// Reading a camera folder can take long, so the page that shows this calls it, and leaving the page stops it.
    func findLatest() async {
        guard let camera, let storage = storages.first, let folder = try? await folder(at: camera.path, storage: storage.id), let objects = try? await listing(folder), !Task.isCancelled else { return }
        cameraCount = objects.count { !$0.isFolder }
        let photos = objects.filter { FileKind($0).hasThumbnail && !$0.name.hasPrefix(".") }.sorted { ($0.modified ?? .distantPast, $0.name) > ($1.modified ?? .distantPast, $1.name) }
        latest = photos.prefix(8).map { Entry(object: $0, parent: camera.path) }
    }

    /// The camera folder, as pictures and the newest first.
    func openCamera() {
        guard let camera else { return }
        viewMode = .grid
        sort = TableSort("date", ascending: false)
        open(path: camera.path)
    }

    var pinnedShortcuts: [Shortcut] { pins.map { Shortcut(symbol: "pin", title: $0.last ?? "", path: $0, isPinned: true) } }

    func togglePin(_ path: [String]) {
        if let index = pins.firstIndex(of: path) { pins.remove(at: index) } else { pins.append(path) }
        Self.save(pins, "pins.\(deviceKey)")
    }

    static func load<T: Decodable>(_: T.Type, _ key: String) -> T? { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    static func save<T: Encodable>(_ value: T, _ key: String) { UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key) }

    // MARK: Keeping folders alike

    func addPair(_ entry: Entry, macFolder: URL, direction: SyncPair.Direction) {
        let pair = SyncPair(storage: entry.object.storage, devicePath: entry.path, macPath: macFolder.path, direction: direction)
        pairs.append(pair)
        Self.save(pairs, "pairs.\(deviceKey)")
        compare(pair)
    }

    func removePair(_ pair: SyncPair) {
        pairs.removeAll { $0.id == pair.id }
        Self.save(pairs, "pairs.\(deviceKey)")
    }

    func compare(_ pair: SyncPair) {
        guard let device else { return }
        toast = Toast(t("Comparing “\(pair.name)”…"))
        Task {
            do {
                listings = [:]
                let folder = try await folder(at: pair.devicePath, storage: pair.storage), local = URL(fileURLWithPath: pair.macPath)
                let plan = switch pair.direction {
                case .toDevice: try await device.planUpload([local], to: folder, contentsOnly: true)
                case .toMac: try await device.planDownload(listing(folder), to: local)
                }
                toast = nil
                if plan.identicalCount == plan.fileCount { toast = Toast(t("“\(pair.name)” is up to date")) } else { sheet = .syncPreview(pair, plan) }
            } catch { report(error) }
        }
    }

    func runPair(_ pair: SyncPair) {
        guard let device else { return }
        let local = URL(fileURLWithPath: pair.macPath)
        switch pair.direction {
        case .toDevice: transfers.add(.upload([local], storage: pair.storage, path: pair.devicePath, contentsOnly: true, cleanup: nil), title: pair.name, policy: .update)
        case .toMac:
            Task {
                do {
                    let objects = try await device.list(folder(at: pair.devicePath, storage: pair.storage))
                    transfers.add(.download(objects, paths: objects.map { pair.devicePath + [$0.name] }, storage: pair.storage, local), title: pair.name, policy: .update)
                } catch { report(error) }
            }
        }
    }

    // MARK: Changing files

    func makeFolder(_ name: String) {
        guard let device, let folder = path.last?.folder else { return }
        change { try await device.makeFolder(name, in: folder) } then: { self.selection = [$0.id] }
    }

    func rename(_ entry: Entry, to name: String) {
        guard let device, name != entry.object.name else { return }
        change { try await device.rename(entry.object, to: name) }
    }

    func delete(_ entries: [Entry]) {
        guard let device else { return }
        change { for entry in entries { try await device.delete(entry.object) } } then: { _ in
            self.toast = Toast(t(entries.count, one: "“\(entries[0].object.name)” deleted", many: "\(entries.count) items deleted"))
        }
    }

    func move(_ ids: [UInt32], to target: Entry) {
        guard let device else { return }
        let moving = rows.filter { ids.contains($0.id) && $0.id != target.id }
        change { for entry in moving { try await device.move(entry.object, to: target.object.folder) } }
    }

    private func change<T>(_ work: @escaping () async throws -> T, then: @escaping (T) -> Void = { _ in }) {
        Task {
            do {
                let result = try await work()
                await reload()
                then(result)
            } catch {
                await reload()
                report(error)
            }
        }
    }

    private func reload() async {
        refresh()
        await loading?.value
    }

    // MARK: Copying

    func upload(_ urls: [URL], into entry: Entry? = nil) {
        guard let last = path.last, !urls.isEmpty else { return }
        let names = entry.map(\.path) ?? pathNames
        transfers.add(.upload(urls, storage: last.folder.storage, path: names, contentsOnly: false, cleanup: nil))
    }

    /// Where things go when nobody has said where: Downloads, or the top folder of what has none.
    var inbox: [String] { shortcuts.first { $0.symbol == "arrow.down.circle" }?.path ?? [] }

    func uploadToInbox(_ urls: [URL]) {
        guard let storage = storages.first, !urls.isEmpty else { return }
        transfers.add(.upload(urls, storage: storage.id, path: inbox, contentsOnly: false, cleanup: nil))
    }

    func chooseInbox() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = t("Copy")
        if panel.runModal() == .OK { uploadToInbox(panel.urls) }
    }

    func chooseUpload() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = t("Copy")
        if panel.runModal() == .OK { upload(panel.urls) }
    }

    /// Copies what is inside a ZIP. Thousands of small files cost the console less this way than unpacking there.
    func chooseArchive() {
        guard let last = path.last else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.prompt = t("Unpack and copy")
        guard panel.runModal() == .OK, let archive = panel.url else { return }
        let names = pathNames
        toast = Toast(t("Unpacking “\(archive.lastPathComponent)”…"))
        Task {
            do {
                let folder = try await Archive.unpack(archive)
                transfers.add(.upload([folder], storage: last.folder.storage, path: names, contentsOnly: true, cleanup: folder), title: archive.lastPathComponent)
            } catch { report(error) }
        }
    }

    func download(_ entries: [Entry], to folder: URL) {
        guard let storage = path.first?.folder.storage, !entries.isEmpty else { return }
        transfers.add(.download(entries.map(\.object), paths: entries.map(\.path), storage: storage, folder))
    }

    func chooseDownload(_ entries: [Entry]) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = t("Save here")
        if panel.runModal() == .OK, let url = panel.url { download(entries, to: url) }
    }

    static var downloads: URL { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0] }

    // MARK: Looking at files

    func preview(_ entries: [Entry]) {
        guard let device, let entry = entries.first, !entry.object.isFolder else { return }
        guard entry.object.size < 1 << 30 else { toast = Toast(t("“\(entry.object.name)” is too big to look at without copying it."), isError: true); return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mtpformac-preview/\(entry.id)-\(entry.object.size)")
        let url = folder.appendingPathComponent(entry.object.name.replacingOccurrences(of: "/", with: ":"))
        if FileManager.default.fileExists(atPath: url.path) { previewURL = url; return }
        toast = entry.object.size > 20_000_000 ? Toast(t("Opening “\(entry.object.name)”…")) : nil
        Task {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try await device.download(entry.object, to: url)
                toast = nil
                previewURL = url
            } catch { report(error) }
        }
    }

    func thumbnail(_ entry: Entry) async -> NSImage? {
        guard FileKind(entry.object).hasThumbnail, let device else { return nil }
        let key = "\(entry.id)|\(entry.object.size)" as NSString
        if let known = thumbnails.object(forKey: key) { return known }
        guard let data = try? await device.thumbnail(of: entry.object), let image = NSImage(data: data) else { return nil }
        thumbnails.setObject(image, forKey: key)
        return image
    }
}

enum Archive {
    /// bsdtar refuses entries that would land outside the folder.
    static func unpack(_ archive: URL) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mtpformac-zip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
            process.arguments = ["-xf", archive.path, "-C", folder.path]
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
        guard status == 0 else {
            try? FileManager.default.removeItem(at: folder)
            throw MTPError.local(t("“\(archive.lastPathComponent)” cannot be unpacked."))
        }
        return folder
    }
}

/// What a file is, by its extension.
enum FileKind {
    case folder, image, video, audio, archive, document, text, code, app, game, other

    init(_ object: MTPObject) { self = object.isFolder ? .folder : Self.of(object.name) }

    static func of(_ name: String) -> FileKind {
        switch (name as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "bmp", "tif", "tiff", "dng", "raw", "svg": .image
        case "mp4", "mkv", "mov", "avi", "webm", "3gp", "m4v", "wmv", "ts": .video
        case "mp3", "m4a", "flac", "wav", "ogg", "opus", "aac", "wma", "aiff": .audio
        case "zip", "rar", "7z", "tar", "gz", "xz", "zst": .archive
        case "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "odt", "epub", "pages", "numbers", "key": .document
        case "txt", "md", "log", "csv", "ini", "cfg", "conf": .text
        case "json", "xml", "js", "py", "lua", "html", "css", "yml", "yaml", "toml", "sh", "rb": .code
        case "apk", "xapk", "apks", "exe", "dmg", "nro", "ovl": .app
        case "nsp", "xci", "nsz", "nup", "gba", "nds", "sfc", "iso", "rom", "sav": .game
        default: .other
        }
    }

    var hasThumbnail: Bool { if case .image = self { true } else if case .video = self { true } else { false } }

    /// Each kind has its colour, so that a folder can be read at a glance.
    var tint: NSColor {
        switch self {
        case .folder: Theme.NS.folder
        case .image: Self.teal
        case .video: Self.violet
        case .audio: Self.pink
        case .archive: Self.sand
        case .document: Self.blue
        case .code, .text: Self.cyan
        case .app: Self.green
        case .game: Self.coral
        case .other: Theme.NS.secondary
        }
    }

    private static let teal = Theme.dynamic(0x0F7F6B, 0x4FD1B5), violet = Theme.dynamic(0x7446C4, 0xB493FF), pink = Theme.dynamic(0xB8316F, 0xFF86B3), sand = Theme.dynamic(0x86641A, 0xDDB868)
    private static let blue = Theme.dynamic(0x2766C2, 0x78B1FF), cyan = Theme.dynamic(0x1B7189, 0x7BD0E6), green = Theme.dynamic(0x3C7A26, 0x98DC7C), coral = Theme.dynamic(0xB5432A, 0xFF937A)

    var symbol: String {
        switch self {
        case .folder: "folder.fill"
        case .image: "photo"
        case .video: "film"
        case .audio: "music.note"
        case .archive: "archivebox"
        case .document: "doc.richtext"
        case .text: "doc.text"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .app: "app"
        case .game: "gamecontroller"
        case .other: "doc"
        }
    }

    var label: String {
        switch self {
        case .folder: t("Folder")
        case .image: t("Image")
        case .video: t("Video")
        case .audio: t("Audio")
        case .archive: t("Archive")
        case .document: t("Document")
        case .text: t("Text")
        case .code: t("Code")
        case .app: t("App")
        case .game: t("Game")
        case .other: t("File")
        }
    }
}
