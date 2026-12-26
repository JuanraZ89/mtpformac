import AppKit
import MTPforMacUI
import MTPKit
import SwiftUI

Lingo.shared.add(MTPforMacUISpanish.table)
Lingo.shared.add(MTPSpanish.table)
Lingo.shared.add(appSpanish)
UserDefaults.standard.register(defaults: [SettingKey.takeOver: true, SettingKey.assistantAsks: true])
if CommandLine.arguments.contains(AssistantRelay.argument) { AssistantRelay.run() }

MainActor.assumeIsolated {
    if let folder = Snapshot.argument("--icon") {
        do { try AppIcon.write(to: URL(fileURLWithPath: folder)) } catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
    } else if let output = Snapshot.output {
        let model = AppModel()
        AppDelegate.promises = PromiseKeeper(model: model)
        Snapshot.run(SnapshotRoot(model: model), to: output, steps: SnapshotScenes.steps(Snapshot.argument("--scene") ?? "overview", model))
    } else {
        MTPforMacApp.main()
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    static var model: AppModel?
    static var promises: PromiseKeeper?
    static var assistant: Assistant?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Appearance.applySaved()
        Updater.shared.present = { isShown in
            guard let model = Self.model else { return }
            if isShown { if model.sheet == nil { model.sheet = .update } } else if case .update = model.sheet { model.sheet = nil }
        }
        Updater.shared.start()
        guard let model = Self.model else { return }
        Self.promises = PromiseKeeper(model: model)
        Self.assistant = Assistant(model: model)
        Self.assistant?.update()
        model.start(simulating: Snapshot.argument("--demo").map { URL(fileURLWithPath: $0) })
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { model.cameBack() } }
    }

    func applicationWillTerminate(_ notification: Notification) { Self.assistant?.stop() }

    func applicationDidBecomeActive(_ notification: Notification) { Self.model?.cameBack() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { Self.model?.transfers.isBusy != true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = Self.model else { return .terminateNow }
        if model.transfers.isBusy {
            let alert = NSAlert()
            alert.messageText = t("There is a copy going on")
            alert.informativeText = t("If you quit now, it stays unfinished.")
            alert.addButton(withTitle: t("Keep copying"))
            alert.addButton(withTitle: t("Quit"))
            if alert.runModal() == .alertFirstButtonReturn { return .terminateCancel }
        }
        model.disconnect()
        // Time for the device to hear that the session is over.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

struct MTPforMacApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: AppModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        AppDelegate.model = model
    }

    var body: some Scene {
        Window("MTP for Mac", id: "main") {
            RootView(model: model).frame(minWidth: 900, minHeight: 560)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 820)
        .commands {
            CommandGroup(after: .appInfo) { Button(t("Look for updates…")) { Updater.shared.check() }.disabled(!Updater.shared.isAvailable) }
            CommandGroup(replacing: .newItem) {
                Button(t("Copy here…")) { model.chooseUpload() }.keyboardShortcut("o").disabled(model.connection != .ready)
                Button(t("Copy the contents of a ZIP…")) { model.chooseArchive() }.keyboardShortcut("o", modifiers: [.command, .shift]).disabled(model.connection != .ready)
                Button(t("New folder")) { model.sheet = .newFolder }.keyboardShortcut("n", modifiers: [.command, .shift]).disabled(model.connection != .ready)
                Divider()
                Button(t("Save to Downloads")) { model.download(model.selectedEntries, to: AppModel.downloads) }.keyboardShortcut("s").disabled(model.selection.isEmpty)
                Button(t("Save to…")) { model.chooseDownload(model.selectedEntries) }.keyboardShortcut("s", modifiers: [.command, .shift]).disabled(model.selection.isEmpty)
            }
            CommandGroup(after: .pasteboard) {
                Button(t("Search")) { model.page = .files; NotificationCenter.default.post(name: .focusSearch, object: nil) }.keyboardShortcut("f")
            }
            CommandGroup(replacing: .appSettings) { Button(t("Settings…")) { model.page = .settings }.keyboardShortcut(",") }
            CommandGroup(before: .toolbar) {
                Button(t("List")) { model.viewMode = .list }.keyboardShortcut("1")
                Button(t("Thumbnails")) { model.viewMode = .grid }.keyboardShortcut("2")
                Button(model.showsMac ? t("Hide the Mac") : t("See the Mac alongside")) { model.showsMac.toggle() }.keyboardShortcut("d")
                Button(model.showsHidden ? t("Hide hidden files") : t("Show hidden files")) { model.showsHidden.toggle() }.keyboardShortcut(".", modifiers: [.command, .shift])
                Button(t("Refresh")) { model.refresh() }.keyboardShortcut("r")
                Divider()
            }
            CommandMenu(t("Go")) {
                Button(t("Back")) { model.goBack() }.keyboardShortcut("[").disabled(!model.canGoBack)
                Button(t("Forward")) { model.goForward() }.keyboardShortcut("]").disabled(!model.canGoForward)
                Button(t("Parent folder")) { model.goUp() }.keyboardShortcut(.upArrow).disabled(model.path.count < 2)
                Divider()
                Button(t("Overview")) { model.page = .overview }.keyboardShortcut("9")
                Button(t("Transfers")) { model.page = .transfers }.keyboardShortcut("0")
            }
            CommandGroup(replacing: .help) { Button(t("Try it without a device")) { model.showDemo() } }
        }
    }
}

/// Hidden windows do not present sheets, so the picture gets them on top.
private struct SnapshotRoot: View {
    let model: AppModel
    var body: some View {
        ZStack {
            RootView(model: model)
            if let sheet = model.sheet {
                Color.black.opacity(0.45).ignoresSafeArea()
                SheetView(model: model, sheet: sheet).clipShape(.rect(cornerRadius: 14, style: .continuous))
            }
        }
    }
}

/// Screens to draw with `--snapshot`.
@MainActor enum SnapshotScenes {
    static func steps(_ name: String, _ model: AppModel) -> [() -> Void] {
        if name == "empty" { return [{}] }
        if name == "blocked" { return [{ model.pretend(.inUse("ptpcamerad")) }] }
        if name == "released" { return [{ model.pretend(.none, [.simulated(root: URL(fileURLWithPath: "/"), name: "Pixel 11")]) }] }
        if name == "docking" { return [{ model.pretend(.connecting("Switch 2")) }, {}] }
        let start: () -> Void = { model.showsMac = false; model.viewMode = .list; model.showDemo() }
        switch name {
        case "grid": return [start, { model.open(path: ["DCIM", "Camera"]) }, { model.viewMode = .grid; model.selection = Set(model.rows.prefix(2).map(\.id)) }, {}]
        case "camera": return [start, { model.open(path: ["DCIM", "Camera"]) }, { model.selection = Set(model.rows.prefix(3).map(\.id)) }]
        case "mac": return [start, { model.open(model.storages[0]); model.showsMac = true }]
        case "search": return [start, { model.page = .files; model.filter = "a" }, { model.searchEverywhere() }]
        case "settings": return [start, { model.page = .settings }]
        case "files": return [start, { model.open(model.storages[0]) }]
        case "copy", "copying", "home":
            atexit { try? FileManager.default.removeItem(atPath: "/tmp/mtpformac-\(getpid())") }
            return [start, { model.open(path: ["DCIM"]) }, {
                model.download(model.rows, to: URL(fileURLWithPath: "/tmp/mtpformac-\(getpid())/Photos"))
            }, { if name == "copy" { model.page = .transfers } else if name == "home" { model.page = .overview } }, {}]
        case "claude": return [start, { model.sheet = .assistantDelete(DeletionRequest(Array(model.rows.prefix(2)))) }]
        case "delete": return [start, { model.sheet = .delete(Array(model.rows.prefix(2))) }]
        case "rename": return [start, { model.sheet = .rename(model.rows[0]) }]
        case "update": return [start, { Updater.shared.pretend(.found, DemoContent.release); model.sheet = .update }]
        case "sync": return [start, { model.sheet = .sync(model.rows[0]) }]
        default: return [start, {}]
        }
    }
}
