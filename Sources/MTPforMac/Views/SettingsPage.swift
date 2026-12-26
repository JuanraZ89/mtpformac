import MTPforMacUI
import MTPKit
import SwiftUI

struct SettingsPage: View {
    @Bindable var model: AppModel
    @AppStorage(SettingKey.conflicts) private var conflicts = ""
    @AppStorage(SettingKey.verify) private var verify = false
    @AppStorage(SettingKey.takeOver) private var takesOver = true
    @AppStorage(SettingKey.assistant) private var assistant = ""
    @AppStorage(SettingKey.assistantAsks) private var assistantAsks = true

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(t("Settings"))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsSection(t("Look"), "paintpalette") {
                        LookSettings()
                        SettingRow(t("Show hidden files")) { Toggle(t("Show hidden files"), isOn: $model.showsHidden).toggleStyle(.switch) }
                    }
                    SettingsSection(t("Copies"), "arrow.up.arrow.down") {
                        SettingRow(t("When the file is already there")) {
                            Picker(t("When the file is already there"), selection: $conflicts) {
                                Text(t("Ask")).tag("")
                                Text(t("Copy only what has changed")).tag(ConflictPolicy.update.rawValue)
                                Text(t("Replace")).tag(ConflictPolicy.replace.rawValue)
                                Text(t("Keep both")).tag(ConflictPolicy.keepBoth.rawValue)
                                Text(t("Leave it")).tag(ConflictPolicy.skip.rawValue)
                            }
                            .fixedSize()
                        }
                        SettingRow(t("Check each copy"), detail: t("Reads the file back from the device and compares it. It takes twice as long.")) { Toggle(t("Check each copy"), isOn: $verify).toggleStyle(.switch) }
                    }
                    SettingsSection(t("Connection"), "cable.connector") {
                        SettingRow(t("Ask macOS for the device"), detail: t("macOS's own camera importer takes phones as soon as they are plugged in.")) { Toggle(t("Ask macOS for the device"), isOn: $takesOver).toggleStyle(.switch) }
                    }
                    SettingsSection("Claude", "text.bubble") {
                        SettingRow(t("What it can do with the device")) {
                            Picker(t("What it can do with the device"), selection: $assistant) {
                                Text(t("Nothing")).tag(AssistantAccess.off.rawValue)
                                Text(t("Look, and copy to the Mac")).tag(AssistantAccess.look.rawValue)
                                Text(t("Everything")).tag(AssistantAccess.all.rawValue)
                            }
                            .fixedSize()
                            .onChange(of: assistant) { AppDelegate.assistant?.update() }
                        }
                        if assistant == AssistantAccess.all.rawValue {
                            SettingRow(t("Ask me before it deletes anything")) { Toggle(t("Ask me before it deletes anything"), isOn: $assistantAsks).toggleStyle(.switch) }
                        }
                        if assistant != AssistantAccess.off.rawValue {
                            SettingRow(t("Connect it")) {
                                HStack(spacing: 8) {
                                    Button("Claude Code") { copy(AssistantSetup.command, t("Copied. Paste it in the terminal.")) }.buttonStyle(.action())
                                    Button("Claude Desktop") { copy(AssistantSetup.configuration, t("Copied. Paste it in claude_desktop_config.json.")) }.buttonStyle(.action())
                                }
                            }
                        }
                    }
                    UpdateSettings()
                }
                .frame(maxWidth: 640)
                .padding(28)
                .frame(maxWidth: .infinity)
            }
        }
    }
    private func copy(_ text: String, _ message: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        model.toast = Toast(message)
    }
}

/// What each Claude needs to find this app.
enum AssistantSetup {
    private static var program: String { Bundle.main.executablePath ?? "" }
    static var command: String { "claude mcp add --scope user mtpformac -- '\(program.replacingOccurrences(of: "'", with: "'\\''"))' \(AssistantRelay.argument)" }
    static var configuration: String {
        let servers = ["mcpServers": ["mtpformac": ["command": program, "args": [AssistantRelay.argument]] as [String: Any]]]
        return (try? JSONSerialization.data(withJSONObject: servers, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
