import Foundation

struct TransactionDraft {
    static let amountEntryLocale = Locale(identifier: "en_US_POSIX")

    var note: String = ""
    var amount: String = ""
    private(set) var currency: Currency?
    var type: TransactionType = .expense
    var occurredOn: Date = TransactionDate.today()
    var categoryId: UUID?
    var subcategoryId: UUID?
    var tags: [String] = []

    var parsedAmount: Int? {
        currency?.parseAmount(amount.replacingOccurrences(of: ",", with: "."),
                              locale: Self.amountEntryLocale)
    }

    var keypadDigits: String {
        get { parsedAmount.map(String.init) ?? "" }
        set {
            // The keypad is empty while an amount is incompatible with the selected currency.
            let existingDigits = keypadDigits
            guard newValue != existingDigits, let currency else { return }

            let digits = newValue.compactMap(\.wholeNumberValue)
                .filter { (0 ... 9).contains($0) }
                .map(String.init)
                .joined()

            // Let users shorten a saved amount that already exceeds the entry limit.
            guard digits.count <= max(9 + currency.fractionDigits, existingDigits.count) else { return }
            amount = Int(digits).map { currency.amountEntryText($0) } ?? ""
        }
    }

    init(currency: Currency = .euro) {
        self.currency = currency
    }

    init(transaction: Transaction) {
        note = transaction.note
        currency = Currency(code: transaction.currencyCode)

        if let currency {
            amount = currency.amountEntryText(transaction.amount)
        }

        categoryId = transaction.categoryId
        subcategoryId =
            transaction.subcategoryId
        tags = transaction.tags
        type = transaction.type
        occurredOn = transaction.occurredOn
    }

    mutating func selectCurrency(_ newCurrency: Currency) {
        guard newCurrency != currency else { return }

        if let currency, let parsedAmount {
            amount = currency.amountEntryText(parsedAmount)
        }
        currency = newCurrency
    }
}
