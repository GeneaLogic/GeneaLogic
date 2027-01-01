import SwiftUI

/// The app's Settings window (slice 105): how it updates itself, for now.
struct SettingsView: View {
    let updater: AppUpdater

    var body: some View {
        Form {
            Section {
                Toggle("Automatically check for updates", isOn: checks)
                Toggle("Automatically download and install updates", isOn: installs)
                    .disabled(!updater.canInstallAutomatically)
            } footer: {
                if !updater.isOn {
                    Text("This is a development build, which doesn't update itself.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .disabled(!updater.isOn)
        }
        .formStyle(.grouped)
        .frame(width: Layout.settingsWidth)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var checks: Binding<Bool> {
        Binding(get: { updater.checksAutomatically }, set: updater.setChecksAutomatically)
    }

    private var installs: Binding<Bool> {
        Binding(get: { updater.installsAutomatically }, set: updater.setInstallsAutomatically)
    }
}
