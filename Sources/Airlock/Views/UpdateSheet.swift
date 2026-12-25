import AirlockUI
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
        case .found: t("Airlock \(version) is out")
        case .downloading: t("Downloading \(version)")
        case .installing: t("Installing \(version)")
        case .ready: t("Airlock \(version) is ready")
        case .failed: t("The update did not work")
        }
    }

    private var detail: String? {
        switch updater.phase {
        case .idle, .latest: "Airlock \(Updater.version)"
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
                        Rectangle().fill(Theme.glow).frame(width: 6, height: 6).offset(y: -2)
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

    /// The door, which opens as the new version comes in.
    private var banner: some View {
        ZStack {
            Theme.backdrop
            RadialGradient(colors: [Theme.glow.opacity(0.30), .clear], center: .center, startRadius: 0, endRadius: 250)
            Blueprint()
            Hatch(openness: openness, mood: mood).frame(width: 250, height: 250).offset(y: 30).shadow(color: .black.opacity(0.4), radius: 18, y: 8)
                .animation(.easeInOut(duration: 0.8), value: openness)
        }
    }

    private var openness: Double {
        switch updater.phase {
        case .idle, .latest, .looking, .failed: 0
        case .found: 0.35
        case .downloading(let part): 0.35 + 0.45 * (part ?? 0)
        case .installing, .ready: 0.92
        }
    }

    private var mood: Hatch.Mood {
        switch updater.phase {
        case .looking, .downloading, .installing: .working
        case .failed: .alarm
        case .idle, .latest, .found, .ready: .waiting
        }
    }
}
