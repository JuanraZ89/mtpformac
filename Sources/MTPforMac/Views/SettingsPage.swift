import MTPforMacUI
import MTPKit
import SwiftUI

struct SettingsPage: View {
    @Bindable var model: AppModel
    @AppStorage(SettingKey.conflicts) private var conflicts = ""
    @AppStorage(SettingKey.verify) private var verify = false
    @AppStorage(SettingKey.takeOver) private var takesOver = true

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
                    UpdateSettings()
                }
                .frame(maxWidth: 640)
                .padding(28)
                .frame(maxWidth: .infinity)
            }
        }
    }
}
