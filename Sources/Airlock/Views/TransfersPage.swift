import AirlockUI
import MTPKit
import SwiftUI

/// The copy in progress, always at the bottom of the window.
struct TransferDock: View {
    static let height: CGFloat = 78
    let model: AppModel, item: Transfer
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 14) {
            Ring(item.progress.fraction, tint: item.state == .paused ? Theme.tertiary : Theme.glow, width: 5) {
                Image(systemName: item.isUpload ? "arrow.up" : "arrow.down").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.accentText)
            }
            .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                Text(item.statusLine).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 12)
            Sparkline(item.speeds.suffix(120)).frame(width: 110, height: 30)
            if item.speed > 0 { BigSpeed(item.speed, size: 18).frame(minWidth: 96, alignment: .trailing) }
            TransferButtons(model: model, item: item)
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .frame(height: 62)
        .floating(radius: 14)
        .overlay { if isHovered { Plate(14).strokeBorder(Theme.glow.opacity(0.35)) } }
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture { model.page = .transfers }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }
}

private struct TransferButtons: View {
    let model: AppModel, item: Transfer
    var body: some View {
        HStack(spacing: 2) {
            if item.state == .running || item.state == .paused {
                IconButton(item.state == .paused ? "play.fill" : "pause.fill", item.state == .paused ? t("Go on") : t("Pause")) { model.transfers.togglePause(item) }
            }
            if !item.isFinished {
                IconButton("xmark", t("Cancel")) { model.transfers.cancel(item) }
            } else {
                if !item.failures.isEmpty || item.state != .done { IconButton("arrow.clockwise", t("Try again")) { model.transfers.retry(item) }.disabled(model.device == nil) }
                IconButton("xmark", t("Remove from the list")) { model.transfers.remove(item) }
            }
        }
    }
}

extension Transfer {
    var statusLine: String {
        switch state {
        case .waiting: return t("Waiting")
        case .preparing: return t("Working out what to copy…")
        case .asking: return t("Waiting for your answer")
        case .paused: return t("Paused") + " · " + counts
        case .running:
            if progress.isVerifying { return t("Checking “\(progress.currentName)”") }
            return [counts, remaining.map { t("\(Format.duration($0)) left") }].compactMap { $0 }.joined(separator: " · ")
        case .done:
            var parts = [Count.files(progress.filesDone - failures.count), Format.bytes(progress.bytesDone)]
            if elapsed >= 1 { parts.append(Format.duration(elapsed)) }
            if progress.filesSkipped > 0 { parts.append(t("\(progress.filesSkipped) already there")) }
            if !failures.isEmpty { parts.append(t("\(failures.count) not copied")) }
            return parts.joined(separator: " · ")
        case .cancelled: return t("Cancelled")
        case .interrupted: return t("It goes on when you plug the device in again")
        case .failed(let message): return message
        }
    }

    private var counts: String { t("\(progress.filesDone) of \(Count.files(progress.filesTotal))") }
}

struct TransfersPage: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(t("Transfers")) {
                if model.transfers.items.contains(where: \.isFinished) { Button(t("Remove finished")) { model.transfers.clearFinished() }.buttonStyle(.action(.ghost)) }
            }
            if model.transfers.items.isEmpty {
                EmptyState("arrow.up.arrow.down", t("Nothing copied yet"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if let active = model.transfers.active { ActiveTransfer(model: model, item: active).padding(.bottom, 10) }
                        ForEach(model.transfers.items.filter { !$0.isActive }) { TransferCard(model: model, item: $0) }
                    }
                    .padding(20)
                    .frame(maxWidth: 1000)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

/// The copy that is going on: the Mac, the door, the device, and everything that flies between them.
private struct ActiveTransfer: View {
    let model: AppModel, item: Transfer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                    Text(place(item)).font(.system(size: 12.5)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 12)
                TransferButtons(model: model, item: item)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            HStack(spacing: 0) {
                DeviceArt(kind: .laptop, isAwake: true).frame(height: 92).shadow(color: .black.opacity(0.4), radius: 12, y: 8)
                FlowTunnel(isUpload: item.isUpload, speed: item.speed, isRunning: item.state == .running).frame(height: 176)
                DeviceArt(kind: .init(model.current), isAwake: true).frame(height: DeviceArt.Kind(model.current) == .phone ? 128 : 74).shadow(color: .black.opacity(0.4), radius: 12, y: 8)
            }
            .padding(.horizontal, 26)
            HStack(alignment: .bottom, spacing: 28) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(Format.percent(item.progress.fraction)).display(44).monospacedDigit().foregroundStyle(Theme.text).contentTransition(.numericText())
                    Text(item.statusLine).font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 2) {
                    BigSpeed(item.speed, size: 30)
                    Text("\(Format.bytes(item.progress.bytesDone)) / \(Format.bytes(item.progress.bytesTotal))").font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.secondary)
                }
            }
            .padding(.horizontal, 22)
            ProgressLine(item.progress.fraction, tint: item.state == .paused ? Theme.tertiary : Theme.glow, height: 8).padding(.horizontal, 22).padding(.top, 14)
            if !item.progress.currentName.isEmpty {
                Text(item.progress.currentName).font(.system(size: 12)).foregroundStyle(Theme.tertiary).lineLimit(1).truncationMode(.middle).padding(.horizontal, 22).padding(.top, 10)
            }
            if item.speeds.count > 3 {
                SpeedChart(speedSamples, window: max(30, Double(item.speeds.count) / 2), showsUpload: false).frame(height: 130).padding(.horizontal, 22).padding(.top, 22)
            }
        }
        .padding(.bottom, 20)
        .background {
            ZStack {
                RadialGradient(colors: [Theme.glow.opacity(0.15), .clear], center: UnitPoint(x: 0.82, y: 0.28), startRadius: 0, endRadius: 420)
                RadialGradient(colors: [Theme.counter.opacity(0.13), .clear], center: UnitPoint(x: 0.12, y: 0.28), startRadius: 0, endRadius: 380)
                Blueprint().frame(height: 230).frame(maxHeight: .infinity, alignment: .top)
            }
            .clipShape(Plate(16))
        }
        .card(radius: 16)
    }

    private var speedSamples: [SpeedSample] {
        let now = Date()
        return item.speeds.enumerated().map { SpeedSample(date: now.addingTimeInterval(Double($0.offset - item.speeds.count + 1) * 0.5), down: $0.element) }
    }
}

@MainActor private func place(_ item: Transfer) -> String { item.isUpload ? t("To the device, in \(item.place)") : t("To the Mac, in \(item.place)") }

private struct TransferCard: View {
    let model: AppModel, item: Transfer
    @State private var showsFailures = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 13) {
                icon
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                    Text(place(item)).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 12)
                Text(item.statusLine).font(.system(size: 12.5).monospacedDigit()).foregroundStyle(Theme.secondary).lineLimit(2).multilineTextAlignment(.trailing)
                TransferButtons(model: model, item: item)
            }
            if !item.failures.isEmpty {
                DisclosureGroup(isExpanded: $showsFailures) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(item.failures.prefix(200)) { failure in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(failure.path).foregroundStyle(Theme.text).textSelection(.enabled)
                                Text(failure.error.localizedDescription).foregroundStyle(Theme.secondary)
                            }
                        }
                        if item.failures.count > 200 { Text(t("and \(item.failures.count - 200) more")).foregroundStyle(Theme.secondary) }
                    }
                    .font(.system(size: 12)).padding(.top, 6).frame(maxWidth: .infinity, alignment: .leading)
                } label: {
                    Label(t(item.failures.count, one: "1 file not copied", many: "\(item.failures.count) files not copied"), systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.danger)
                }
            }
        }
        .padding(14)
        .card()
    }

    private var icon: some View {
        let look: (String, Color) = switch item.state {
        case .done: item.failures.isEmpty ? ("checkmark", Theme.success) : ("exclamationmark", Theme.warning)
        case .failed: ("exclamationmark", Theme.danger)
        case .cancelled: ("xmark", Theme.tertiary)
        case .interrupted: ("cable.connector", Theme.warning)
        default: (item.isUpload ? "arrow.up" : "arrow.down", Theme.accentText)
        }
        return Image(systemName: look.0).font(.system(size: 13, weight: .bold)).foregroundStyle(look.1)
            .frame(width: 34, height: 34)
            .background(look.1.opacity(0.15), in: Plate(10))
    }
}
