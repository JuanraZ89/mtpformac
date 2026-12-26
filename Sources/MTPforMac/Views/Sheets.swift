import MTPforMacUI
import MTPKit
import SwiftUI

struct SheetView: View {
    let model: AppModel, sheet: AppModel.Sheet

    var body: some View {
        switch sheet {
        case .update: UpdateSheet()
        case .newFolder: NameDialog(title: t("New folder"), button: t("Create"), initial: "") { model.makeFolder($0) }
        case .rename(let entry): NameDialog(title: t("Rename"), button: t("Rename"), initial: entry.object.name) { model.rename(entry, to: $0) }
        case .delete(let entries): DeleteDialog(entries: entries) { model.delete(entries) }
        case .assistantDelete(let request): AssistantDeleteDialog(request: request)
        case .conflicts(let item): ConflictDialog(model: model, item: item)
        case .sync(let entry): SyncDialog(model: model, entry: entry)
        case .syncPreview(let pair, let plan): SyncPreview(model: model, pair: pair, plan: plan)
        }
    }
}

private struct NameDialog: View {
    let title: String, button: String, initial: String, action: (String) -> Void
    @State private var name = ""
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    private var clean: String { name.trimmingCharacters(in: .whitespaces) }
    private var problem: String? {
        if clean.contains(where: { "/\\:*?\"<>|".contains($0) }) { return t("These cannot be used: / \\ : * ? \" < > |") }
        return clean.utf16.count > 254 ? t("It is too long.") : nil
    }

    var body: some View {
        Dialog(title, width: 380) {
            VStack(alignment: .leading, spacing: 6) {
                TextInput(t("Name"), text: $name).focused($isFocused).onSubmit(submit)
                if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(Theme.danger) }
            }
        } buttons: {
            Button(t("Cancel")) { dismiss() }.buttonStyle(.action(.ghost)).keyboardShortcut(.cancelAction)
            Button(button, action: submit).buttonStyle(.action(.primary)).keyboardShortcut(.defaultAction).disabled(clean.isEmpty || problem != nil)
        }
        .onAppear { name = initial; isFocused = true }
    }

    private func submit() {
        guard !clean.isEmpty, problem == nil else { return }
        dismiss()
        action(clean)
    }
}

private struct DeleteDialog: View {
    let entries: [Entry], action: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Dialog(t(entries.count, one: "Delete “\(entries[0].object.name)”?", many: "Delete \(entries.count) items?")) {
            Text(t("The device has no Trash: this cannot be undone.") + (entries.contains { $0.object.isFolder } ? " " + t("Folders go with everything inside them.") : ""))
                .fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button(t("Cancel")) { dismiss() }.buttonStyle(.action(.ghost)).keyboardShortcut(.cancelAction)
            Button(t("Delete")) { dismiss(); action() }.buttonStyle(.action(.danger))
        }
    }
}

/// The person did not start this one, so it says exactly what would go.
private struct AssistantDeleteDialog: View {
    let request: DeletionRequest
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let entries = request.entries
        Dialog(t(entries.count, one: "Claude wants to delete “\(entries[0].object.name)”", many: "Claude wants to delete \(entries.count) items"), width: 470) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(entries.prefix(6)) { entry in
                        Label(entry.path.joined(separator: "/"), systemImage: entry.object.isFolder ? "folder" : "doc").lineLimit(1).truncationMode(.middle).foregroundStyle(Theme.text)
                    }
                    if entries.count > 6 { Text(t("and \(entries.count - 6) more")) }
                }
                .font(.system(size: 12.5))
                Text(t("The device has no Trash: this cannot be undone.") + (entries.contains { $0.object.isFolder } ? " " + t("Folders go with everything inside them.") : ""))
                    .fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            Button(t("Do not delete")) { dismiss() }.buttonStyle(.action(.ghost)).keyboardShortcut(.cancelAction)
            Button(t("Delete")) { request.answer(true); dismiss() }.buttonStyle(.action(.danger))
        }
        .onDisappear { request.answer(false) }
    }
}

private struct ConflictDialog: View {
    let model: AppModel, item: Transfer
    @State private var choice = ConflictPolicy.update
    @State private var remembers = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Dialog(t(item.conflicts, one: "1 file is already there", many: "\(item.conflicts) files are already there"), width: 470) {
            VStack(alignment: .leading, spacing: 4) {
                option(.update, t("Copy only what has changed"), item.identical == 0 ? nil : t(item.identical, one: "1 that is the same stays as it is", many: "\(item.identical) that are the same stay as they are"))
                option(.replace, t("Replace all"), nil)
                option(.keepBoth, t("Keep both"), t("The new copy gets a number"))
                option(.skip, t("Leave the ones already there"), nil)
                Toggle(t("Always do the same"), isOn: $remembers).toggleStyle(.checkbox).foregroundStyle(Theme.text).padding(.top, 8)
            }
        } buttons: {
            Button(t("Cancel the copy")) { dismiss(); model.transfers.cancel(item) }.buttonStyle(.action(.ghost)).keyboardShortcut(.cancelAction)
            Button(t("Copy")) {
                if remembers { UserDefaults.standard.set(choice.rawValue, forKey: SettingKey.conflicts) }
                dismiss()
                model.transfers.answer(item, choice)
            }
            .buttonStyle(.action(.primary)).keyboardShortcut(.defaultAction)
        }
        .interactiveDismissDisabled()
    }

    private func option(_ value: ConflictPolicy, _ title: String, _ detail: String?) -> some View {
        OptionRow(title: title, detail: detail, isOn: choice == value) { choice = value }
    }
}

struct OptionRow: View {
    let title: String, detail: String?, isOn: Bool, action: () -> Void
    @State private var isHovered = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: isOn ? "largecircle.fill.circle" : "circle").font(.system(size: 14)).foregroundStyle(isOn ? Theme.accentText : Theme.tertiary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).foregroundStyle(Theme.text)
                    if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(Theme.secondary) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 42)
            .background(isOn ? Theme.selection : isHovered ? Theme.hover : .clear, in: .rect(cornerRadius: 8, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(isOn ? Theme.glow.opacity(0.35) : .clear) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct SyncDialog: View {
    let model: AppModel, entry: Entry
    @State private var direction = SyncPair.Direction.toMac
    @State private var folder: URL?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Dialog(t("Sync “\(entry.object.name)”"), width: 460) {
            VStack(alignment: .leading, spacing: 4) {
                OptionRow(title: t("From the device to the Mac"), detail: t("The camera's photos, for example"), isOn: direction == .toMac) { direction = .toMac }
                OptionRow(title: t("From the Mac to the device"), detail: t("Your music, for example"), isOn: direction == .toDevice) { direction = .toDevice }
                HStack(spacing: 10) {
                    Image(systemName: "laptopcomputer").foregroundStyle(Theme.secondary)
                    Text(folder.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? t("Folder on the Mac")).foregroundStyle(folder == nil ? Theme.secondary : Theme.text).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button(t("Choose…"), action: choose).buttonStyle(.action())
                }
                .padding(.top, 10)
                Text(t("Copies what is new or has changed. It deletes nothing.")).font(.system(size: 12)).padding(.top, 8)
            }
        } buttons: {
            Button(t("Cancel")) { dismiss() }.buttonStyle(.action(.ghost)).keyboardShortcut(.cancelAction)
            Button(t("Compare")) {
                guard let folder else { return }
                dismiss()
                model.addPair(entry, macFolder: folder, direction: direction)
            }
            .buttonStyle(.action(.primary)).keyboardShortcut(.defaultAction).disabled(folder == nil)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = t("Choose")
        if panel.runModal() == .OK { folder = panel.url }
    }
}

private struct SyncPreview: View {
    let model: AppModel, pair: SyncPair, plan: TransferPlan
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let changed = plan.changedPaths
        Dialog(pair.direction == .toMac ? t("\(Count.files(changed.count)) to copy to the Mac") : t("\(Count.files(changed.count)) to copy to the device"), width: 490) {
            VStack(alignment: .leading, spacing: 10) {
                Text(t(plan.identicalCount, one: "1 is up to date.", many: "\(plan.identicalCount) are up to date."))
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(changed.prefix(500), id: \.self) { Text($0).font(.system(size: 12)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle) }
                        if changed.count > 500 { Text(t("and \(changed.count - 500) more")).font(.system(size: 12)) }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(220, CGFloat(changed.count) * 21 + 22))
                .field()
            }
        } buttons: {
            Button(t("Not now")) { dismiss() }.buttonStyle(.action(.ghost)).keyboardShortcut(.cancelAction)
            Button(t("Copy")) { dismiss(); model.runPair(pair) }.buttonStyle(.action(.primary)).keyboardShortcut(.defaultAction)
        }
    }
}
