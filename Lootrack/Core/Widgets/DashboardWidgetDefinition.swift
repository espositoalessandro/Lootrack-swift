import Foundation

nonisolated enum DashboardWidgetType: String, Codable, CaseIterable, Hashable, Sendable {
    case numeric
    case chart
}

nonisolated enum WidgetChartStyle: String, Codable, CaseIterable, Hashable, Sendable {
    case line
    case candlesticks

    var defaultZoom: Double { self == .candlesticks ? 0 : 1 }
}

nonisolated enum DashboardWidgetWidth: Int, Codable, Hashable, Sendable {
    case single = 1
    case full = 2
}

nonisolated enum WidgetAggregation: String, Codable, CaseIterable, Hashable, Sendable {
    case total
    case mean
    case median
    case minimum
    case maximum
}

nonisolated enum WidgetOperation: String, Codable, CaseIterable, Hashable, Sendable {
    case add
    case subtract
}

nonisolated enum WidgetGrouping: String, Codable, CaseIterable, Hashable, Sendable {
    case day
    case week
    case month
    case year
}

nonisolated enum WidgetTimeRange: Codable, Hashable, Sendable {
    case allTime
    case currentWeek
    case currentMonth
    case currentYear
    case custom(start: Date, end: Date)
}

nonisolated struct WidgetFilter: Codable, Hashable, Sendable {
    var timeRange: WidgetTimeRange
    var transactionType: TransactionType?
    var minimumAmount: Decimal?
    var maximumAmount: Decimal?
    var categoryIds: Set<UUID>
    var subcategoryIds: Set<UUID>
    var tags: Set<String>
    
    init(
        timeRange: WidgetTimeRange = .allTime,
        transactionType: TransactionType? = nil,
        minimumAmount: Decimal? = nil,
        maximumAmount: Decimal? = nil,
        categoryIds: Set<UUID> = [],
        subcategoryIds: Set<UUID> = [],
        tags: Set<String> = []
    ) {
        self.timeRange = timeRange
        self.transactionType = transactionType
        self.minimumAmount = minimumAmount
        self.maximumAmount = maximumAmount
        self.categoryIds = categoryIds
        self.subcategoryIds = subcategoryIds
        self.tags = tags
    }

    private enum CodingKeys: String, CodingKey {
        case timeRange, transactionType, minimumAmount, maximumAmount, categoryIds, subcategoryIds, tags
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case categoryId, subcategoryId, tag
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)

        timeRange = try container.decode(WidgetTimeRange.self, forKey: .timeRange)
        transactionType = try container.decodeIfPresent(TransactionType.self, forKey: .transactionType)
        minimumAmount = try container.decodeIfPresent(Decimal.self, forKey: .minimumAmount)
        maximumAmount = try container.decodeIfPresent(Decimal.self, forKey: .maximumAmount)
        categoryIds = try container.decodeIfPresent(Set<UUID>.self, forKey: .categoryIds)
            ?? legacy.decodeIfPresent(UUID.self, forKey: .categoryId).map { [$0] } ?? []
        subcategoryIds = try container.decodeIfPresent(Set<UUID>.self, forKey: .subcategoryIds)
            ?? legacy.decodeIfPresent(UUID.self, forKey: .subcategoryId).map { [$0] } ?? []
        tags = try container.decodeIfPresent(Set<String>.self, forKey: .tags)
            ?? legacy.decodeIfPresent(String.self, forKey: .tag).map { [$0] } ?? []
    }
}

nonisolated struct WidgetValue: Codable, Hashable, Sendable {
    var name: String
    var filter: WidgetFilter
    var aggregation: WidgetAggregation
    
    init(name: String = "", filter: WidgetFilter = WidgetFilter(), aggregation: WidgetAggregation = .total) {
        self.name = name
        self.filter = filter
        self.aggregation = aggregation
    }
}

nonisolated struct WidgetTerm: Codable, Hashable, Sendable {
    var operation: WidgetOperation
    var value: WidgetValue
}

nonisolated struct DashboardWidgetDefinition: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    
    var title: String
    var description: String?
    var type: DashboardWidgetType
    var primaryValue: WidgetValue
    var additionalValues: [WidgetTerm]
    var grouping: WidgetGrouping?
    var chartStyle: WidgetChartStyle?
    var chartZoom: Double?
    var showOverallValue: Bool?
    var showSignedOverallValue: Bool?
    var colorGraphBySign: Bool?

    private enum CodingKeys: String, CodingKey {
        case id, title, description, type, primaryValue, additionalValues, grouping, chartStyle, chartZoom
        case showOverallValue = "showOverallTotal"
        case showSignedOverallValue = "showSignedOverallTotal"
        case colorGraphBySign
    }
    
    var width: DashboardWidgetWidth {
        switch type {
        case .numeric:
                .single
        case .chart:
                .full
        }
    }
    
    init(
        id: UUID = UUID(),
        title: String,
        description: String? = nil,
        type: DashboardWidgetType,
        primaryValue: WidgetValue,
        additionalValues: [WidgetTerm] = [],
        grouping: WidgetGrouping? = nil,
        chartStyle: WidgetChartStyle? = nil,
        chartZoom: Double? = nil,
        showOverallValue: Bool = false,
        showSignedOverallValue: Bool = false,
        colorGraphBySign: Bool = false
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.type = type
        self.primaryValue = primaryValue
        self.additionalValues = additionalValues
        self.grouping = grouping
        self.chartStyle = type == .chart ? chartStyle ?? .line : nil
        self.chartZoom = self.chartStyle.map { chartZoom ?? $0.defaultZoom }
        self.showOverallValue = type == .chart ? showOverallValue : nil
        self.showSignedOverallValue = showSignedOverallValue
        self.colorGraphBySign = type == .chart ? colorGraphBySign : nil
    }
}

