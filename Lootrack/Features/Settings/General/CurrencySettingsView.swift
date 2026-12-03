import SwiftUI

struct CurrencySettingsView: View {
    @Environment(AppSettings.self)
    private var settings

    @Environment(\.dismiss)
    private var dismiss

    @State
    private var searchText = ""

    var body: some View {
        List {
            Section {
                Button {
                    settings.currencyCode = nil
                    dismiss()
                } label: {
                    SelectionRow(title: systemTitle,
                                 selected: settings.currencyCode == nil)
                }
            }

            Section {
                ForEach(CurrencyOption.matching(searchText, locale: settings.resolvedLocale)) { option in
                    Button {
                        settings.currencyCode = option.id
                        dismiss()
                    } label: {
                        CurrencyOptionRow(option: option, isSelected: settings.currencyCode == option.id)
                    }
                }
            }
        }
        .navigationTitle("Currency")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText,
                    prompt: "Search currencies")
    }

    private var systemTitle: String {
        "\(String(localized: "System")) (\(settings.resolvedCurrencyCode))"
    }
}
