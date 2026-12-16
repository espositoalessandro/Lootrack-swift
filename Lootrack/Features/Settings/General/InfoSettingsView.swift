import SwiftUI

struct InfoSettingsView: View {
    #if DEBUG && os(iOS) && !targetEnvironment(macCatalyst)
        @Environment(ProvisioningService.self)
        private var provisioningService

        @Environment(\.locale)
        private var locale
    #endif

    var body: some View {
        List {
            Section {
                LabeledContent("Version", value: BuildInfo.version)
                LabeledContent("Build", value: BuildInfo.buildNumber)
                LabeledContent("Commit", value: BuildInfo.commitSHA)
            }

            #if DEBUG && os(iOS) && !targetEnvironment(macCatalyst)
                if let expirationDate = provisioningService.expirationDate {
                    Section("Development provisioning") {
                        LabeledContent("Expires") {
                            Text(expirationDate, format: .dateTime.year().month().day().hour().minute().locale(locale))
                        }

                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            let validity = ProvisioningValidity(expirationDate: expirationDate, now: context.date)
                            LabeledContent("Remaining validity") {
                                Text(validity.formatted(locale: locale))
                                    .foregroundStyle(validityColor(for: validity.status))
                            }
                        }
                    }
                }
            #endif
        }
        .navigationTitle("Info")
        .navigationBarTitleDisplayMode(.inline)
    }

    #if DEBUG && os(iOS) && !targetEnvironment(macCatalyst)
        private func validityColor(for status: ProvisioningValidity.Status) -> Color {
            switch status {
            case .healthy: .green
            case .warning: .orange
            case .critical, .expired: .red
            }
        }
    #endif
}
