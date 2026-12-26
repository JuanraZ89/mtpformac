import AppKit
import MTPforMacUI
import MTPKit
import SwiftUI
@preconcurrency import UserNotifications

enum Count {
    static func files(_ count: Int) -> String { t(count, one: "1 file", many: "\(count) files") }
    static func items(_ count: Int) -> String { t(count, one: "1 item", many: "\(count) items") }
}

enum TransferRequest {
    /// `cleanup` is a temporary folder to remove when the copy ends.
    case upload([URL], storage: UInt32, path: [String], contentsOnly: Bool, cleanup: URL?)
    /// Handles change when the device is plugged in again; paths do not.
    case download([MTPObject], paths: [[String]], storage: UInt32, URL)
}

@MainActor @Observable final class Transfer: Identifiable {
    enum State: Equatable { case waiting, preparing, asking, running, paused, done, cancelled, interrupted, failed(String) }

    let id = UUID()
    let title: String
    let isUpload: Bool
    let place: String
    fileprivate(set) var state = State.waiting
    fileprivate(set) var progress = TransferProgress()
    fileprivate(set) var failures: [TransferFailure] = []
    fileprivate(set) var speeds: [Double] = []
    fileprivate(set) var started: Date?
    fileprivate(set) var elapsed: TimeInterval = 0
    fileprivate(set) var conflicts = 0
    fileprivate(set) var identical = 0

    @ObservationIgnored fileprivate var request: TransferRequest
    @ObservationIgnored fileprivate var control = TransferControl()
    @ObservationIgnored fileprivate var policy: ConflictPolicy?
    @ObservationIgnored fileprivate var memory = TransferMemory()
    @ObservationIgnored fileprivate var answer: CheckedContinuation<ConflictPolicy?, Never>?
    @ObservationIgnored fileprivate var completions: [(Error?) -> Void] = []
    @ObservationIgnored private var lastSample: (date: Date, bytes: UInt64)?

    init(_ request: TransferRequest, title: String?, policy: ConflictPolicy?) {
        self.request = request
        self.policy = policy
        switch request {
        case .upload(let urls, _, let path, _, _):
            isUpload = true
            self.title = title ?? (urls.count == 1 ? urls[0].lastPathComponent : t("\(urls.count) items"))
            place = "/" + path.joined(separator: "/")
        case .download(let objects, _, _, let folder):
            isUpload = false
            self.title = title ?? (objects.count == 1 ? objects[0].name : t("\(objects.count) items"))
            place = (folder.path as NSString).abbreviatingWithTildeInPath
        }
    }

    var isActive: Bool { [.preparing, .asking, .running, .paused].contains(state) }
    var isFinished: Bool { !isActive && state != .waiting && state != .interrupted }
    var speed: Double { speeds.suffix(4).reduce(0, +) / Double(max(1, min(4, speeds.count))) }
    var remaining: Double? {
        guard state == .running, speed > 1, progress.bytesTotal > progress.bytesDone else { return nil }
        let average = speeds.suffix(20).reduce(0, +) / Double(min(20, speeds.count))
        return average > 1 ? Double(progress.bytesTotal - progress.bytesDone) / average : nil
    }

    fileprivate func sample() {
        guard state == .running else { lastSample = nil; return }
        let now = Date()
        if let last = lastSample {
            let interval = now.timeIntervalSince(last.date)
            if interval > 0 { speeds.append(Double(progress.bytesDone - min(last.bytes, progress.bytesDone)) / interval) }
            if speeds.count > 240 { speeds.removeFirst() }
            elapsed += interval
        }
        lastSample = (now, progress.bytesDone)
    }
}

/// Copies one thing after another. A cable that comes loose only pauses the queue.
@MainActor @Observable final class TransferQueue {
    private(set) var items: [Transfer] = []
    @ObservationIgnored private unowned let model: AppModel
    @ObservationIgnored private var runner: Task<Void, Never>?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var activity: NSObjectProtocol?

    init(model: AppModel) { self.model = model }

    var active: Transfer? { items.first(where: \.isActive) }
    var isBusy: Bool { active != nil }
    var waitingCount: Int { items.count { $0.state == .waiting } }
    /// Bytes since the app was opened.
    var copied: UInt64 { removed + items.reduce(0) { $0 + $1.progress.bytesDone } }
    private var removed: UInt64 = 0
    var unfinishedCount: Int { items.count { $0.isActive || $0.state == .waiting || $0.state == .interrupted } }

    @discardableResult
    func add(_ request: TransferRequest, title: String? = nil, policy: ConflictPolicy? = nil, completion: ((Error?) -> Void)? = nil) -> Transfer {
        let item = Transfer(request, title: title, policy: policy)
        if let completion { item.completions.append(completion) }
        items.insert(item, at: 0)
        pump()
        return item
    }

    func togglePause(_ item: Transfer) {
        switch item.state {
        case .running: item.control.pause(); item.state = .paused
        case .paused: item.control.resume(); item.state = .running
        default: break
        }
    }

    func cancel(_ item: Transfer) {
        item.control.cancel()
        item.answer?.resume(returning: nil)
        item.answer = nil
        if item.state == .waiting || item.state == .interrupted { finish(item, .cancelled) }
    }

    func retry(_ item: Transfer) {
        item.failures = []
        item.control = TransferControl()
        item.state = .waiting
        pump()
    }

    func clearFinished() { items.filter(\.isFinished).forEach(remove) }
    func remove(_ item: Transfer) {
        guard item.isFinished, let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        removed += item.progress.bytesDone
        items.remove(at: index)
    }

    func answer(_ item: Transfer, _ policy: ConflictPolicy?) {
        item.answer?.resume(returning: policy)
        item.answer = nil
    }

    func deviceLeft() {
        for item in items where item.isActive { item.control.cancel(); answer(item, nil) }
    }

    /// Goes on with what the cable cut short.
    func deviceReturned() {
        for item in items where item.state == .interrupted { retry(item) }
        pump()
    }

    private func pump() {
        guard runner == nil, model.device != nil else { return }
        runner = Task {
            while let next = items.last(where: { $0.state == .waiting }), let device = model.device {
                await run(next, on: device)
            }
            runner = nil
            ticker?.cancel()
            ticker = nil
            activity.map(ProcessInfo.processInfo.endActivity)
            activity = nil
            NSApp.dockTile.badgeLabel = nil
        }
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Copying files")
        ticker = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                active?.sample()
                NSApp.dockTile.badgeLabel = active.map { $0.progress.fraction.formatted(.percent.precision(.fractionLength(0))) }
            }
        }
    }

    private func run(_ item: Transfer, on device: MTPDevice) async {
        item.state = .preparing
        item.started = item.started ?? Date()
        do {
            let plan = try await plan(item, on: device)
            if item.control.isCancelled { return finish(item, model.device == nil ? .interrupted : .cancelled) }
            item.conflicts = plan.conflictCount
            item.identical = plan.identicalCount
            guard let policy = await policy(for: item, plan) else { return finish(item, model.device == nil ? .interrupted : .cancelled) }
            item.policy = policy
            if item.memory.isEmpty { try checkSpace(plan, policy) }

            item.state = .running
            let result = await device.run(plan, policy: policy, verify: UserDefaults.standard.bool(forKey: SettingKey.verify), memory: item.memory, control: item.control) { progress in
                Task { @MainActor in if item.isActive { item.progress = progress } }
            }
            item.progress = result.progress
            item.failures = result.failures
            item.memory = result.memory
            switch result.stoppedBy {
            case nil: finish(item, .done)
            case .cancelled? where model.device != nil: finish(item, .cancelled)
            case let error?:
                finish(item, .interrupted)
                if model.device != nil { model.report(error) }
            }
        } catch {
            let error = error as? MTPError ?? .local(error.localizedDescription)
            if error.endsConnection {
                finish(item, .interrupted)
                if model.device != nil { model.report(error) }
            } else { finish(item, error == .cancelled ? .cancelled : .failed(error.localizedDescription)) }
        }
        if model.device != nil { model.contentsChanged() }
    }

    private func plan(_ item: Transfer, on device: MTPDevice) async throws -> TransferPlan {
        switch item.request {
        case .upload(let urls, let storage, let path, let contentsOnly, _):
            return try await device.planUpload(urls, to: model.folder(at: path, storage: storage), contentsOnly: contentsOnly)
        case .download(let objects, let paths, let storage, let folder):
            // Look the files up again if this is a second try after plugging in.
            var current: [MTPObject] = []
            for (object, path) in zip(objects, paths) {
                let parent = try await model.folder(at: Array(path.dropLast()), storage: storage)
                if let match = try await model.listing(parent).first(where: { $0.name == object.name }) { current.append(match) }
            }
            guard !current.isEmpty else { throw MTPError.local(t("Those files are no longer on the device.")) }
            return try await device.planDownload(current, to: folder)
        }
    }

    private func policy(for item: Transfer, _ plan: TransferPlan) async -> ConflictPolicy? {
        if let policy = item.policy { return policy }
        if plan.conflictCount == 0 { return .update }
        if let saved = ConflictPolicy(rawValue: UserDefaults.standard.string(forKey: SettingKey.conflicts) ?? "") { return saved }
        item.state = .asking
        model.sheet = .conflicts(item)
        let answer = await withCheckedContinuation { item.answer = $0 }
        return answer
    }

    private func checkSpace(_ plan: TransferPlan, _ policy: ConflictPolicy) throws {
        guard plan.direction == .toDevice, policy == .replace || policy == .keepBoth || plan.conflictCount == 0, let storage = model.storage, storage.capacity > 0 else { return }
        if plan.byteCount > storage.free { throw MTPError.local(t("It does not fit: it needs \(Format.bytes(plan.byteCount)) and there are \(Format.bytes(storage.free)) left.")) }
    }

    private func finish(_ item: Transfer, _ state: Transfer.State) {
        item.state = state
        if state == .interrupted { return }
        if case .upload(_, _, _, _, let cleanup?) = item.request, item.failures.isEmpty { try? FileManager.default.removeItem(at: cleanup) }
        let error: Error? = switch state {
        case .done: item.failures.first?.error
        case .failed(let message): MTPError.local(message)
        default: CocoaError(.userCancelled)
        }
        item.completions.forEach { $0(error) }
        item.completions = []
        announce(item)
    }

    private func announce(_ item: Transfer) {
        guard item.state == .done, Bundle.main.bundleIdentifier != nil else { return }
        let failed = item.failures.count
        if NSApp.isActive {
            if failed > 0 { model.toast = Toast(t(failed, one: "One file was not copied. Transfers says why.", many: "\(failed) files were not copied. Transfers says why."), isError: true) }
            return
        }
        let content = UNMutableNotificationContent()
        content.title = failed > 0 ? t("Copy finished with errors") : t("Copy finished")
        content.body = "\(item.title): \(Count.files(item.progress.filesDone - failed)), \(Format.bytes(item.progress.bytesDone))"
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            if granted { center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) }
        }
    }
}
