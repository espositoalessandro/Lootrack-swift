import Foundation

nonisolated struct Currency: Equatable, Sendable {
    static let euro = Currency(code: "EUR")!
    static let supportedCodes = ISOCurrencyMinorUnits.byCode.keys.sorted()

    let code: String
    let fractionDigits: Int

    init?(code: String) {
        let code = code.uppercased()
        guard let fractionDigits = ISOCurrencyMinorUnits.byCode[code] else {
            return nil
        }

        self.code = code
        self.fractionDigits = fractionDigits
    }

    /// Parses an ungrouped amount from a localized amount field into minor units.
    func parseAmount(_ text: String, locale: Locale) -> Int? {
        var number = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isNegative = number.first == "-"
        if isNegative || number.first == "+" {
            number.removeFirst()
        }

        let parts = number.components(separatedBy: locale.decimalSeparator ?? ".")
        let whole = parts[0]
        let fraction = parts.count == 2 ? parts[1] : ""

        guard parts.count <= 2,
              parts.count == 1 || !fraction.isEmpty,
              !whole.isEmpty || !fraction.isEmpty,
              fraction.count <= fractionDigits,
              let wholeDigits = Self.asciiDigits(whole),
              let fractionalDigits = Self.asciiDigits(fraction)
        else {
            return nil
        }

        let sign = isNegative ? "-" : ""
        let trailingZeros = String(repeating: "0", count: fractionDigits - fractionalDigits.count)
        return Int(sign + wholeDigits + fractionalDigits + trailingZeros)
    }

    func majorUnits(for amount: Int) -> Decimal {
        Decimal(amount) / pow(Decimal(10), fractionDigits)
    }

    func amountEntryText(_ amount: Int) -> String {
        NSDecimalNumber(decimal: majorUnits(for: amount)).stringValue
    }

    func symbol(locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = locale
        formatter.currencyCode = code
        return formatter.currencySymbol ?? code
    }

    func formattedAmount(
        _ amount: Int,
        locale: Locale,
        sign: Decimal.FormatStyle.Currency.Configuration.SignDisplayStrategy = .automatic
    ) -> String {
        majorUnits(for: amount).formatted(.currency(code: code)
            .precision(.fractionLength(fractionDigits))
            .sign(strategy: sign)
            .locale(locale))
    }

    private static func asciiDigits(_ text: String) -> String? {
        var digits = ""
        for scalar in text.unicodeScalars {
            guard scalar.properties.numericType == .decimal,
                  let value = Character(scalar).wholeNumberValue
            else {
                return nil
            }
            digits.append(String(value))
        }
        return digits
    }
}
