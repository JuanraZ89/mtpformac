import AppKit
import MTPforMacUI
import MTPKit
import SwiftUI

struct MacFile: Identifiable, Equatable {
    var url: URL, isFolder: Bool, size: UInt64, modified: Date?
    var id: URL { url }
    var name: String { url.lastPathComponent }
}

/// The Mac's side of the window.
@MainActor @Observable final class MacBrowser {
    private(set) var folder = AppModel.downloads
    private(set) var rows: [MacFile] = []
    private(set) var error: String?
    var selection: Set<URL> = []
    var sort = TableSort("date", ascending: false) { didSet { arrange() } }
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var isStarted = false

    func start() { if !isStarted { isStarted = true; open(folder) } }

    func open(_ url: URL) {
        folder = url.standardizedFileURL
        selection = []
        reload()
        watch()
    }

    func goUp() { if folder.path != "/" { open(folder.deletingLastPathComponent()) } }

    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = folder
        panel.prompt = t("Open")
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func reload() {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        do {
            let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
            rows = urls.map { url in
                let values = try? url.resourceValues(forKeys: keys)
                return MacFile(url: url, isFolder: values?.isDirectory ?? false, size: UInt64(values?.fileSize ?? 0), modified: values?.contentModificationDate)
            }
            error = nil
        } catch {
            rows = []
            self.error = t("macOS does not let this folder be seen.")
        }
        arrange()
    }

    private func arrange() {
        let ascending = sort.ascending
        rows.sort { a, b in
            if sort.column == "name", a.isFolder != b.isFolder { return a.isFolder }
            switch sort.column {
            case "size" where a.size != b.size: return (a.size < b.size) == ascending
            case "date" where a.modified != b.modified: return ((a.modified ?? .distantPast) < (b.modified ?? .distantPast)) == ascending
            default: return (a.name.localizedStandardCompare(b.name) == .orderedAscending) == ascending
            }
        }
    }

    private func watch() {
        watcher?.cancel()
        let descriptor = Darwin.open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.reload() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
    }
}

/// Files on their way out of the window. Finder decides where they land; other parts of the app read the handle.
final class DevicePromise: NSFilePromiseProvider {
    static let handleType = NSPasteboard.PasteboardType("com.juanraz89.mtpformac.handle")
    fileprivate var entry: Entry?

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] { super.writableTypes(for: pasteboard) + [Self.handleType] }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type == Self.handleType ? entry.map { String($0.id) } : super.pasteboardPropertyList(forType: type)
    }

    static func handles(on pasteboard: NSPasteboard) -> [UInt32] {
        (pasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: handleType).flatMap(UInt32.init) }
    }
}

@MainActor final class PromiseKeeper: NSObject, NSFilePromiseProviderDelegate {
    private unowned let model: AppModel
    private var batch: [(entry: Entry, folder: URL, done: (Error?) -> Void)] = []
    private var flush: Task<Void, Never>?

    init(model: AppModel) { self.model = model }

    func promise(for entry: Entry) -> NSFilePromiseProvider {
        let type = entry.object.isFolder ? "public.folder" : "public.data"
        let provider = DevicePromise(fileType: type, delegate: self)
        provider.entry = entry
        return provider
    }

    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        ((provider as? DevicePromise)?.entry?.object.name ?? "file").replacingOccurrences(of: "/", with: ":")
    }

    nonisolated func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { .main }

    /// Finder asks file by file. What it asks for together is copied together.
    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        MainActor.assumeIsolated {
            guard let entry = (provider as? DevicePromise)?.entry else { return completionHandler(CocoaError(.fileNoSuchFile)) }
            batch.append((entry, url.deletingLastPathComponent(), completionHandler))
            flush?.cancel()
            flush = Task {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                let pending = batch
                batch = []
                for (folder, items) in Dictionary(grouping: pending, by: \.folder) {
                    guard let storage = items.first?.entry.object.storage else { continue }
                    model.transfers.add(.download(items.map(\.entry.object), paths: items.map(\.entry.path), storage: storage, folder), policy: .keepBoth) { error in
                        items.forEach { $0.done(error) }
                    }
                }
            }
        }
    }
}
