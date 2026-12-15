import Foundation

enum WidgetDraftTimeRange: String, CaseIterable, Hashable {
    case allTime
    case currentWeek
    case currentMonth
    case currentYear
    case custom

    var title: String {
        switch self {
        case .allTime: "All Time"
        case .currentWeek: "Current Week"
        case .currentMonth: "Current Month"
        case .currentYear: "Current Year"
        case .custom: "Custom"
        }
    }
}

struct WidgetValueDraft: Identifiable, Equatable {
    let id = UUID()

    var name = ""
    var aggregation: WidgetAggregation = .total
    var timeRange: WidgetDraftTimeRange = .currentMonth
    var startDate = Date.now
    var endDate = Date.now
    var transactionType: TransactionType?
    var categoryId: UUID?
    var subcategoryId: UUID?
    var tag = ""
    var minimumAmount = ""
    var maximumAmount = ""

    func title(categories: [Category]) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        if let categoryId {
            return categories.first { $0.id == categoryId }?.name ?? String(localized: "Unavailable Category")
        }
        return transactionType?.rawValue.capitalized ?? String(localized: "All Transactions")
    }

    func summary(categories: [Category], subcategories: [Subcategory]) -> String {
        var parts = [aggregation.rawValue.capitalized, timeRange.title]
        if let transactionType { parts.append(transactionType.rawValue.capitalized) }
        if let categoryId {
            parts.append(categories.first { $0.id == categoryId }?.name ?? String(localized: "Unavailable Category"))
        }
        if let subcategoryId {
            parts.append(subcategories.first { $0.id == subcategoryId }?.name ?? String(localized: "Unavailable Subcategory"))
        }
        if !tag.isEmpty { parts.append("#\(tag)") }
        if !minimumAmount.isEmpty { parts.append("Min: \(minimumAmount)") }
        if !maximumAmount.isEmpty { parts.append("Max: \(maximumAmount)") }
        return parts.joined(separator: " · ")
    }

    func isValid(currency: Currency) -> Bool {
        if timeRange == .custom,
           !Calendar.current.isDate(startDate, inSameDayAs: endDate),
           startDate > endDate
        {
            return false
        }

        let locale = Locale(identifier: "en_US_POSIX")
        let minimum = currency.parseAmount(minimumAmount.replacingOccurrences(of: ",", with: "."), locale: locale)
        let maximum = currency.parseAmount(maximumAmount.replacingOccurrences(of: ",", with: "."), locale: locale)

        if !minimumAmount.isEmpty, minimum == nil || (minimum ?? 0) < 0 { return false }
        if !maximumAmount.isEmpty, maximum == nil || (maximum ?? 0) < 0 { return false }
        if let minimum, let maximum, minimum > maximum { return false }

        return true
    }

    func definition(currency: Currency) -> WidgetValue? {
        guard isValid(currency: currency) else { return nil }

        let range: WidgetTimeRange
        switch timeRange {
        case .allTime: range = .allTime
        case .currentWeek: range = .currentWeek
        case .currentMonth: range = .currentMonth
        case .currentYear: range = .currentYear
        case .custom:
            range = .custom(start: TransactionDate.canonicalizing(startDate, sourceCalendar: .current),
                            end: TransactionDate.canonicalizing(endDate, sourceCalendar: .current))
        }

        let locale = Locale(identifier: "en_US_POSIX")
        let minimum = currency.parseAmount(minimumAmount.replacingOccurrences(of: ",", with: "."), locale: locale)
        let maximum = currency.parseAmount(maximumAmount.replacingOccurrences(of: ",", with: "."), locale: locale)

        return WidgetValue(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            filter: WidgetFilter(timeRange: range,
                                 transactionType: transactionType,
                                 minimumAmount: minimum.map { currency.majorUnits(for: $0) },
                                 maximumAmount: maximum.map { currency.majorUnits(for: $0) },
                                 categoryId: categoryId,
                                 subcategoryId: subcategoryId,
                                 tag: tag.isEmpty ? nil : tag),
            aggregation: aggregation
        )
    }
}

struct WidgetDraft: Equatable {
    var title = ""
    var grouping: WidgetGrouping = .month
    var values: [WidgetValueDraft] = []

    // Operators belong to the gaps between values. Reordering moves only values.
    var operations: [WidgetOperation] = []

    mutating func save(_ value: WidgetValueDraft) {
        if let index = values.firstIndex(where: { $0.id == value.id }) {
            values[index] = value
        } else {
            if !values.isEmpty { operations.append(.add) }
            values.append(value)
        }
    }

    mutating func remove(at offsets: IndexSet) {
        for index in offsets.reversed() {
            if !operations.isEmpty {
                operations.remove(at: max(0, index - 1))
            }
            values.remove(at: index)
        }
    }

    func definition(type: DashboardWidgetType, currency: Currency) -> DashboardWidgetDefinition? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let definitions = values.compactMap { $0.definition(currency: currency) }

        guard let primaryValue = definitions.first,
              definitions.count == values.count,
              operations.count == definitions.count - 1
        else { return nil }

        let additionalValues = zip(operations, definitions.dropFirst()).map { operation, value in
            WidgetTerm(operation: operation, value: value)
        }

        return DashboardWidgetDefinition(title: title,
                                         type: type,
                                         primaryValue: primaryValue,
                                         additionalValues: additionalValues,
                                         grouping: type == .chart ? grouping : nil)
    }
}
