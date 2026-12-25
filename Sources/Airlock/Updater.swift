import AirlockUI
import AppKit
import Sparkle
import SwiftUI

/// New versions, by themselves: Sparkle reads the feed named in Info.plist, checks the signature of what it downloads, and puts
/// it in place when the app quits, or at once if asked to. A copy built by hand has no feed, and is left alone.
@MainActor @Observable final class Updater: NSObject {
    static let shared = Updater()
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"

    /// A version that is already here and only waits for a restart.
    private(set) var ready: String?
    private(set) var isAutomatic = false
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var install: (() -> Void)?

    var isAvailable: Bool { controller != nil }

    func start() {
        guard controller == nil, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        isAutomatic = controller.updater.automaticallyChecksForUpdates
    }

    func setAutomatic(_ isOn: Bool) {
        isAutomatic = isOn
        controller?.updater.automaticallyChecksForUpdates = isOn
        controller?.updater.automaticallyDownloadsUpdates = isOn
    }

    /// Looks for one now, or restarts into the one that is ready.
    func check() { if let install { install() } else { controller?.checkForUpdates(nil) } }

    /// For the pictures.
    func pretend(_ version: String) { ready = version }
}

extension Updater: @preconcurrency SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        ready = item.displayVersionString
        install = immediateInstallHandler
        return true
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) { (ready, install) = (nil, nil) }
}

/// Shown in the sidebar only when there is something to restart into.
struct UpdateRow: View {
    var body: some View {
        if let version = Updater.shared.ready {
            SidebarRow("arrow.down.app", t("Update to \(version)"), tint: Theme.success) { Updater.shared.check() }
                .help(t("It is downloaded. Click to restart into it."))
                .transition(.opacity)
        }
    }
}

struct UpdateSettings: View {
    var body: some View {
        let updater = Updater.shared
        SettingsSection(t("Version"), "arrow.down.app") {
            SettingRow("Airlock \(Updater.version)", detail: updater.ready.map { t("\($0) is ready: it goes in when you quit.") }) {
                Button(updater.ready == nil ? t("Look for updates") : t("Restart now")) { updater.check() }.buttonStyle(.action()).disabled(!updater.isAvailable)
            }
            SettingRow(t("Update by itself"), detail: t("Downloads each new version and puts it in place when you quit.")) {
                Toggle(t("Update by itself"), isOn: Binding { updater.isAutomatic } set: { updater.setAutomatic($0) }).toggleStyle(.switch).disabled(!updater.isAvailable)
            }
        }
    }
}
