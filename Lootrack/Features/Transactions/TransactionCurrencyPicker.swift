import SwiftUI

struct TransactionCurrencyPicker: View {
    let selection: Currency
    let onSelect: (Currency) -> Void

    @Environment(\.locale)
    private var locale

    @State
    private var searchText = ""

    var body: some View {
        let options = CurrencyOption.matching(searchText, locale: locale)

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                TextField("Search currencies", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
            }
            .padding(12)

            Divider()

            if options.isEmpty {
                Text("No matching currencies")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(options) { option in
                    Button {
                        onSelect(option.currency)
                    } label: {
                        CurrencyOptionRow(option: option, isSelected: selection == option.currency)
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.plain)
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .frame(idealWidth: 300, idealHeight: 320)
    }
}
