import Foundation

// Temporary form state for the widget creation UX prototype.
// No transaction queries or persistent widget definitions are involved.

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
    var category = ""
    var subcategory = ""
    var tag = ""
    var minimumAmount = ""
    var maximumAmount = ""

    var categories: [String] {
        switch transactionType {
        case .income:
            ["Salary", "Other Income"]
        case .expense:
            ["Groceries", "Dining Out", "Transport", "Entertainment"]
        case nil:
            ["Groceries", "Dining Out", "Transport", "Entertainment", "Salary", "Other Income"]
        }
    }

    var subcategories: [String] {
        switch category {
        case "Groceries": ["Supermarket", "Bakery"]
        case "Dining Out": ["Restaurants", "Coffee"]
        case "Transport": ["Fuel", "Public Transport"]
        case "Entertainment": ["Cinema", "Games"]
        case "Salary": ["Regular", "Bonus"]
        case "Other Income": ["Gifts", "Other"]
        default: []
        }
    }

    var title: String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        if !category.isEmpty { return category }
        return transactionType?.rawValue.capitalized ?? "All Transactions"
    }

    var summary: String {
        var parts = [aggregation.rawValue.capitalized, timeRange.title]
        if let transactionType { parts.append(transactionType.rawValue.capitalized) }
        if !category.isEmpty { parts.append(category) }
        if !subcategory.isEmpty { parts.append(subcategory) }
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

    // Illustrative amounts only; intentionally not a second transaction evaluator.
    func sampleAmount(currency: Currency) -> Int {
        let base: Int
        switch transactionType {
        case .income: base = 2500
        case .expense: base = 850
        case nil: base = 1200
        }

        let sample: Int
        switch aggregation {
        case .total: sample = base
        case .mean: sample = base / 10
        case .median: sample = base / 12
        case .minimum: sample = base / 50
        case .maximum: sample = base / 2
        }

        return currency.parseAmount(String(sample), locale: Locale(identifier: "en_US_POSIX")) ?? 0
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

    func sampleResult(type: DashboardWidgetType, currency: Currency) -> DashboardWidgetResult {
        let amount = values.enumerated().reduce(0) { result, item in
            let sample = item.element.sampleAmount(currency: currency)
            return result + (item.offset > 0 && operations[item.offset - 1] == .subtract ? -sample : sample)
        }

        guard type == .chart else { return .numeric(amount) }
        guard !values.isEmpty else { return .chart([]) }

        let component: Calendar.Component
        switch grouping {
        case .day: component = .day
        case .week: component = .weekOfYear
        case .month: component = .month
        case .year: component = .year
        }

        let calendar = TransactionDate.calendar
        let now = TransactionDate.today()
        let currentPeriod = calendar.dateInterval(of: component, for: now)?.start ?? now
        let factors = [0.65, 0.9, 0.72, 1.15, 0.85, 1.0]
        let points = factors.enumerated().compactMap { index, factor -> DashboardWidgetChartPoint? in
            guard let date = calendar.date(byAdding: component, value: index - factors.count + 1, to: currentPeriod)
            else { return nil }

            return DashboardWidgetChartPoint(date: date, amount: Int((Double(amount) * factor).rounded()))
        }

        return .chart(points)
    }
}
