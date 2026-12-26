import MTPforMacUI
import SwiftUI

/// What there is to know about a new version, from looking for it to restarting into it.
struct UpdateSheet: View {
    private var updater: Updater { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            banner.frame(height: 168).clipped()
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).display(20).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                    if let detail { Text(detail).font(.system(size: 13)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                switch updater.phase {
                case .found, .ready:
                    if let notes = updater.news?.notes, !notes.isEmpty { list(notes) }
                    Toggle(t("Update by itself from now on"), isOn: Binding { updater.installsByItself } set: { updater.setInstalling($0) })
                        .toggleStyle(.checkbox).font(.system(size: 13)).foregroundStyle(Theme.text)
                case .downloading(let part): progress(part)
                case .looking, .installing: progress(nil)
                case .idle, .latest, .failed: EmptyView()
                }
                HStack(spacing: 8) { Spacer(); buttons }.padding(.top, 4)
            }
            .padding(22)
        }
        .frame(width: 440)
        .sheetSurface()
    }

    private var version: String { updater.news?.version ?? "" }

    private var title: String {
        switch updater.phase {
        case .looking: t("Looking for updates")
        case .idle, .latest: t("You have the latest version")
        case .found: t("MTP for Mac \(version) is out")
        case .downloading: t("Downloading \(version)")
        case .installing: t("Installing \(version)")
        case .ready: t("MTP for Mac \(version) is ready")
        case .failed: t("The update did not work")
        }
    }

    private var detail: String? {
        switch updater.phase {
        case .idle, .latest: "MTP for Mac \(Updater.version)"
        case .found: t("You have \(Updater.version).")
        case .ready: t("It goes in when you quit, or now if you restart.")
        case .failed(let reason): reason
        case .looking, .downloading, .installing: nil
        }
    }

    private func list(_ notes: [String]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(notes, id: \.self) { note in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Circle().fill(Theme.glow).frame(width: 5, height: 5).offset(y: -2)
                        Text(note).font(.system(size: 13)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 190)
        .fixedSize(horizontal: false, vertical: true)
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder private func progress(_ part: Double?) -> some View {
        if let part {
            HStack(spacing: 12) {
                ProgressLine(part)
                Text(Format.percent(part)).font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(Theme.secondary)
            }
            .frame(height: 16)
        } else { ProgressView().progressViewStyle(.linear).tint(Theme.glow).frame(height: 16) }
    }

    @ViewBuilder private var buttons: some View {
        switch updater.phase {
        case .found:
            Button(t("Later")) { updater.later() }.buttonStyle(.action(.ghost)).keyboardShortcut(.cancelAction)
            Button(t("Update now")) { updater.accept() }.buttonStyle(.action(.primary)).keyboardShortcut(.defaultAction)
        case .ready:
            Button(t("Later")) { updater.later() }.buttonStyle(.action(.ghost)).keyboardShortcut(.cancelAction)
            Button(t("Restart now")) { updater.restart() }.buttonStyle(.action(.primary)).keyboardShortcut(.defaultAction)
        case .looking, .downloading: Button(t("Cancel")) { updater.later() }.buttonStyle(.action(.ghost)).keyboardShortcut(.cancelAction)
        case .installing: Button(t("Cancel")) {}.buttonStyle(.action(.ghost)).disabled(true)
        case .idle, .latest: Button(t("Done")) { updater.later() }.buttonStyle(.action(.primary)).keyboardShortcut(.defaultAction)
        case .failed:
            Button(t("Close")) { updater.later() }.buttonStyle(.action(.ghost)).keyboardShortcut(.cancelAction)
            Button(t("Try again")) { updater.check() }.buttonStyle(.action(.primary)).keyboardShortcut(.defaultAction)
        }
    }

    /// The cable, livelier while the new version comes along it.
    private var banner: some View {
        ZStack {
            NightSky(center: .center)
            DeviceScene(kind: .laptop, toMac: isBusy ? 9e7 : 0, center: UnitPoint(x: 0.68, y: 0.44), size: 0.92)
        }
    }

    private var isBusy: Bool {
        switch updater.phase {
        case .downloading, .installing: true
        default: false
        }
    }
}
