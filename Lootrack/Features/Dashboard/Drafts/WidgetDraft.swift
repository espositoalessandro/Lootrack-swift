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
    var transactionType: TransactionType? = .expense
    var categoryIds: Set<UUID> = []
    var subcategoryIds: Set<UUID> = []
    var tags: Set<String> = []
    var minimumAmount = ""
    var maximumAmount = ""

    private var originalMinimumAmount: Decimal?
    private var originalMaximumAmount: Decimal?

    init() {}

    init(value: WidgetValue) {
        name = value.name
        aggregation = value.aggregation

        let filter = value.filter
        transactionType = filter.transactionType
        categoryIds = filter.categoryIds
        subcategoryIds = filter.subcategoryIds
        tags = filter.tags

        originalMinimumAmount = filter.minimumAmount
        originalMaximumAmount = filter.maximumAmount
        minimumAmount = filter.minimumAmount.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
        maximumAmount = filter.maximumAmount.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""

        switch filter.timeRange {
        case .allTime: timeRange = .allTime
        case .currentWeek: timeRange = .currentWeek
        case .currentMonth: timeRange = .currentMonth
        case .currentYear: timeRange = .currentYear
        case .custom(let start, let end):
            timeRange = .custom
            startDate = Self.pickerDate(from: start)
            endDate = Self.pickerDate(from: end)
        }
    }

    private static func pickerDate(from date: Date) -> Date {
        let components = TransactionDate.calendar.dateComponents([.year, .month, .day], from: date)
        return Calendar.current.date(from: components) ?? date
    }

    func title(categories: [Category]) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        if !categoryIds.isEmpty {
            return categoryNames(in: categories).joined(separator: ", ")
        }
        return transactionType?.rawValue.capitalized ?? String(localized: "All Transactions")
    }

    func summary(categories: [Category], subcategories: [Subcategory]) -> String {
        var parts = [aggregation.rawValue.capitalized, timeRange.title]
        if let transactionType { parts.append(transactionType.rawValue.capitalized) }
        if !categoryIds.isEmpty {
            parts.append(categoryNames(in: categories).joined(separator: ", "))
        }
        if !subcategoryIds.isEmpty {
            let names = subcategoryIds.map { id in
                subcategories.first { $0.id == id }?.name ?? String(localized: "Unavailable Subcategory")
            }
            parts.append(names.sorted().joined(separator: ", "))
        }
        if !tags.isEmpty { parts.append(tags.sorted().map { "#\($0)" }.joined(separator: ", ")) }
        if !minimumAmount.isEmpty { parts.append("Min: \(minimumAmount)") }
        if !maximumAmount.isEmpty { parts.append("Max: \(maximumAmount)") }
        return parts.joined(separator: " · ")
    }

    private func categoryNames(in categories: [Category]) -> [String] {
        categoryIds.map { id in
            categories.first { $0.id == id }?.name ?? String(localized: "Unavailable Category")
        }.sorted()
    }

    func isValid(currency: Currency) -> Bool {
        if timeRange == .custom,
           !Calendar.current.isDate(startDate, inSameDayAs: endDate),
           startDate > endDate
        {
            return false
        }

        let minimum = parsedAmount(minimumAmount, original: originalMinimumAmount, currency: currency)
        let maximum = parsedAmount(maximumAmount, original: originalMaximumAmount, currency: currency)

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

        let minimum = parsedAmount(minimumAmount, original: originalMinimumAmount, currency: currency)
        let maximum = parsedAmount(maximumAmount, original: originalMaximumAmount, currency: currency)

        return WidgetValue(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            filter: WidgetFilter(timeRange: range,
                                 transactionType: transactionType,
                                 minimumAmount: minimum,
                                 maximumAmount: maximum,
                                 categoryIds: categoryIds,
                                 subcategoryIds: subcategoryIds,
                                 tags: tags),
            aggregation: aggregation
        )
    }

    private func parsedAmount(_ text: String, original: Decimal?, currency: Currency) -> Decimal? {
        // An existing threshold must round-trip even when the dashboard is now
        // displaying a currency with fewer fractional digits.
        if let original, text == NSDecimalNumber(decimal: original).stringValue {
            return original
        }

        let locale = Locale(identifier: "en_US_POSIX")
        return currency.parseAmount(text.replacingOccurrences(of: ",", with: "."), locale: locale)
            .map { currency.majorUnits(for: $0) }
    }
}

struct WidgetDraft: Equatable {
    private let id: UUID
    var title = ""
    var description = ""
    var grouping: WidgetGrouping = .month
    var chartStyle: WidgetChartStyle = .line
    var showOverallValue = false
    var showSignedOverallValue = false
    var colorGraphBySign = false
    private var selectedChartZoom: Double?
    var chartZoom: Double {
        get { selectedChartZoom ?? chartStyle.defaultZoom }
        set { selectedChartZoom = newValue }
    }
    var values: [WidgetValueDraft] = []

    // Operators belong to the gaps between values. Reordering moves only values.
    var operations: [WidgetOperation] = []

    init() {
        id = UUID()
    }

    init(widget: DashboardWidgetDefinition) {
        id = widget.id
        title = widget.title
        description = widget.description ?? ""
        grouping = widget.grouping ?? .month
        chartStyle = widget.chartStyle ?? .line
        showOverallValue = widget.showOverallValue ?? false
        showSignedOverallValue = widget.showSignedOverallValue ?? false
        colorGraphBySign = widget.colorGraphBySign ?? false
        selectedChartZoom = widget.chartZoom.map { min(1, max(0, $0)) }
        values = [WidgetValueDraft(value: widget.primaryValue)]
            + widget.additionalValues.map { WidgetValueDraft(value: $0.value) }
        operations = widget.additionalValues.map(\.operation)
    }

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

    var trimmedDescription: String? {
        let description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return description.isEmpty ? nil : description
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

        return DashboardWidgetDefinition(id: id,
                                         title: title,
                                         description: trimmedDescription,
                                         type: type,
                                         primaryValue: primaryValue,
                                         additionalValues: additionalValues,
                                         grouping: type == .chart ? grouping : nil,
                                         chartStyle: type == .chart ? chartStyle : nil,
                                         chartZoom: type == .chart ? chartZoom : nil,
                                         showOverallValue: showOverallValue,
                                         showSignedOverallValue: showSignedOverallValue,
                                         colorGraphBySign: colorGraphBySign)
    }
}
