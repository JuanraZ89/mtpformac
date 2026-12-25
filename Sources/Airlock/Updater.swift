import AppKit
import AirlockUI
import Sparkle
import SwiftUI
@preconcurrency import UserNotifications

/// New versions. Sparkle reads the feed named in Info.plist, checks the signature of what it downloads, and puts it in place;
/// what there is to see and to choose is here and in `UpdateSheet`. It says when there is a new one, and only installs it
/// without asking if that was chosen. A copy built by hand has no feed, and is left alone.
@MainActor @Observable final class Updater: NSObject {
    static let shared = Updater()
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"

    struct Release: Equatable { var version = "", notes: [String] = [] }
    /// `ready`: it is here, and only waits for a restart.
    enum Phase: Equatable { case idle, looking, latest, found, downloading(Double?), installing, ready, failed(String) }

    private(set) var phase = Phase.idle
    /// The new version there is, also after leaving it for later.
    private(set) var news: Release?
    private(set) var looksByItself = false
    private(set) var installsByItself = false
    /// Shows the dialog, or takes it away.
    @ObservationIgnored var present: (Bool) -> Void = { _ in }

    @ObservationIgnored private var updater: SPUUpdater?
    @ObservationIgnored private var reply: ((SPUUserUpdateChoice) -> Void)?
    @ObservationIgnored private var cancel: (() -> Void)?
    @ObservationIgnored private var install: (() -> Void)?
    @ObservationIgnored private var expected = 0.0
    @ObservationIgnored private var received = 0.0
    private static let announcedKey = "announcedVersion"
    /// To try the whole way without a hand on the mouse: takes what it finds, and stays closed afterwards.
    private static let takesUpdates = CommandLine.arguments.contains("--take-updates")

    var isAvailable: Bool { updater != nil }

    func start() {
        guard updater == nil, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        do { try updater.start() } catch { NSLog("The updater did not start: %@", error.localizedDescription); return }
        self.updater = updater
        readSettings()
    }

    private func readSettings() {
        looksByItself = updater?.automaticallyChecksForUpdates ?? false
        installsByItself = updater?.automaticallyDownloadsUpdates ?? false
    }

    func setLooking(_ isOn: Bool) { updater?.automaticallyChecksForUpdates = isOn; readSettings() }
    func setInstalling(_ isOn: Bool) { updater?.automaticallyDownloadsUpdates = isOn; readSettings() }

    // MARK: What the person does

    /// Looks for one now, or shows the one there is.
    func check() {
        present(true)
        switch phase {
        case .found, .downloading, .installing, .ready, .looking: return
        case .idle, .latest, .failed: phase = .looking
        }
        Task {
            // One that started by itself may be half way. It ends in something to show, or leaves the way free.
            while phase == .looking, updater?.sessionInProgress == true { try? await Task.sleep(for: .milliseconds(200)) }
            if phase == .looking { updater?.checkForUpdates() }
        }
    }

    func accept() {
        guard phase == .found, let reply else { return }
        self.reply = nil
        phase = .downloading(nil)
        reply(.install)
    }

    /// Closes the dialog. What was found stays in the sidebar.
    func later() {
        let (reply, cancel) = (reply, cancel)
        (self.reply, self.cancel) = (nil, nil)
        if phase != .ready, phase != .installing { phase = .idle }
        present(false)
        reply?(.dismiss)
        cancel?()
    }

    func restart() { if let install { closeAndThen(install) } }

    /// An app with a dialog open refuses to quit.
    private func closeAndThen(_ action: @escaping () -> Void) {
        present(false)
        Task {
            for _ in 0..<40 where NSApp.windows.contains(where: { $0.attachedSheet != nil }) { try? await Task.sleep(for: .milliseconds(50)) }
            action()
        }
    }

    // MARK: What there is

    /// Each version interrupts once. After that it waits in the sidebar.
    func found(_ release: Release, wasAsked: Bool, defaults: UserDefaults = .standard, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        news = release
        guard wasAsked || phase == .looking || defaults.string(forKey: Self.announcedKey) != release.version else { return reply(.dismiss) }
        defaults.set(release.version, forKey: Self.announcedKey)
        self.reply = reply
        phase = .found
        present(true)
        if Self.takesUpdates { return accept() }
        if !wasAsked, !(NSApplication.shared.isActive && NSApplication.shared.occlusionState.contains(.visible)) { notify(release) }
    }

    private func notify(_ release: Release) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = t("Airlock \(release.version) is out")
        content.body = t("Click to see what is new.")
        content.userInfo = ["update": release.version]
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            if granted { center.add(UNNotificationRequest(identifier: "update", content: content, trigger: nil)) }
        }
    }

    /// The lines of a list in Markdown, without their dashes.
    nonisolated static func notes(_ text: String?) -> [String] {
        (text ?? "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .map { $0.hasPrefix("- ") || $0.hasPrefix("* ") ? String($0.dropFirst(2)) : $0 }
    }

    /// For the pictures and the tests.
    func pretend(_ phase: Phase, _ news: Release? = nil) { (self.phase, self.news) = (phase, news) }
}

// MARK: Sparkle asks, this answers

extension Updater: SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) { cancel = cancellation }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        cancel = nil
        found(Release(version: item.displayVersionString, notes: Self.notes(item.itemDescription)), wasAsked: state.userInitiated, reply: reply)
    }

    /// The notes come inside the feed.
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        (phase, news, cancel) = (.latest, nil, nil)
        acknowledgement()
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        (phase, cancel, reply, install) = (.failed(error.localizedDescription), nil, nil, nil)
        present(true)
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        (cancel, expected, received) = (cancellation, 0, 0)
        phase = .downloading(nil)
    }

    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) { expected = Double(length) }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        received += Double(length)
        phase = .downloading(expected > 0 ? min(1, received / expected) : nil)
    }

    func showDownloadDidStartExtractingUpdate() { (phase, cancel) = (.installing, nil) }
    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        phase = .installing
        closeAndThen { reply(.install) }
    }

    /// Something may hold the app open, such as a question about work in progress. Then it can be asked to quit again.
    func showInstallingUpdate(withApplicationTerminated isClosed: Bool, retryTerminatingApplication retry: @escaping () -> Void) {
        if !isClosed { (phase, install) = (.ready, retry) }
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showUpdateInFocus() { present(true) }

    func dismissUpdateInstallation() {
        (reply, cancel) = (nil, nil)
        switch phase {
        case .looking, .found, .downloading, .installing: phase = .idle; present(false)
        case .idle, .latest, .ready, .failed: break
        }
    }
}

extension Updater: SPUUpdaterDelegate {
    /// Only when it installs by itself.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        news = Release(version: item.displayVersionString, notes: Self.notes(item.itemDescription))
        (install, phase) = (immediateInstallHandler, .ready)
        return true
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        install = nil
        if phase == .ready { phase = .idle }
    }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool { !Self.takesUpdates }
}

// MARK: Where it shows

/// In the sidebar, for as long as there is something new.
struct UpdateRow: View {
    var body: some View {
        if let news = Updater.shared.news {
            SidebarRow("arrow.down.app", t("Update to \(news.version)"), tint: Theme.success) { Updater.shared.check() }
                .help(Updater.shared.phase == .ready ? t("It is downloaded, and goes in when you quit.") : t("See what is new"))
                .transition(.opacity)
        }
    }
}

struct UpdateSettings: View {
    var body: some View {
        let updater = Updater.shared
        SettingsSection(t("Version"), "arrow.down.app") {
            SettingRow("Airlock \(Updater.version)", detail: updater.news.map { updater.phase == .ready ? t("\($0.version) is ready: it goes in when you quit.") : t("\($0.version) is out") }) {
                Button(updater.news == nil ? t("Look for updates") : t("See what is new")) { updater.check() }.buttonStyle(.action()).disabled(!updater.isAvailable)
            }
            SettingRow(t("Tell me when there is a new version")) {
                Toggle(t("Tell me when there is a new version"), isOn: Binding { updater.looksByItself } set: { updater.setLooking($0) }).toggleStyle(.switch).disabled(!updater.isAvailable)
            }
            SettingRow(t("Update by itself"), detail: t("Downloads each new version and puts it in place when you quit.")) {
                Toggle(t("Update by itself"), isOn: Binding { updater.installsByItself } set: { updater.setInstalling($0) }).toggleStyle(.switch).disabled(!updater.looksByItself)
            }
        }
    }
}
