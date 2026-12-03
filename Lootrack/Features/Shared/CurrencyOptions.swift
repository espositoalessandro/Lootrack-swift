import SwiftUI

struct CurrencyOption: Identifiable {
    let currency: Currency
    let name: String

    var id: String {
        currency.code
    }

    static func matching(_ query: String, locale: Locale) -> [Self] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)

        return Currency.supportedCodes.compactMap { code in
            Currency(code: code).map { currency in
                CurrencyOption(currency: currency,
                               name: locale.localizedString(forCurrencyCode: code) ?? code)
            }
        }.filter {
            query.isEmpty || $0.name.localizedStandardContains(query) || $0.id.localizedCaseInsensitiveContains(query)
        }.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

struct CurrencyOptionRow: View {
    let option: CurrencyOption
    let isSelected: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(option.name)
                    .foregroundStyle(.primary)

                Text(option.id)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if isSelected {
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
