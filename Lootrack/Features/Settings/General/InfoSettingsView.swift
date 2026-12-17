import Foundation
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
                if let displayVersion {
                    LabeledContent("Version", value: displayVersion)
                }

                if let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                    LabeledContent("Build", value: buildNumber)
                }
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

    private var displayVersion: String? {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
            return nil
        }

        let majorMinor = version.split(separator: ".").prefix(2).joined(separator: ".")
        guard let suffix = Bundle.main.object(forInfoDictionaryKey: "LootrackReleaseSuffix") as? String,
              !suffix.isEmpty else {
            return "v\(majorMinor)"
        }

        return "v\(majorMinor)-\(suffix)"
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
