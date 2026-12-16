import Foundation
import SwiftData

enum BuiltInDashboardWidget: String, CaseIterable, Identifiable {
    case monthlyNet
    case spendingByCategory
    case monthlyBalanceTrend
    case monthlyAverages

    var id: String { "built-in.\(rawValue)" }

    var title: LocalizedStringResource {
        switch self {
        case .monthlyNet: "Monthly Net"
        case .spendingByCategory: "Spending by Category"
        case .monthlyBalanceTrend: "Monthly Balance Trend"
        case .monthlyAverages: "Monthly Averages"
        }
    }

    var symbol: String {
        switch self {
        case .monthlyNet: "arrow.up.arrow.down"
        case .spendingByCategory: "chart.bar.xaxis"
        case .monthlyBalanceTrend: "chart.bar"
        case .monthlyAverages: "sum"
        }
    }
}

enum DashboardWidget: Identifiable {
    case builtIn(BuiltInDashboardWidget, dateRange: ClosedRange<Date>? = nil)
    case custom(DashboardWidgetDefinition)

    var id: String {
        switch self {
        case .builtIn(let widget, _): widget.id
        case .custom(let widget): widget.id.uuidString
        }
    }

    var width: DashboardWidgetWidth {
        switch self {
        case .builtIn: .full
        case .custom(let widget): widget.width
        }
    }
}

@Model
final class DashboardWidgetRecord {
    @Attribute(.unique) var id: String
    private var customDefinition: Data?
    private var builtInRangeStart: Date?
    private var builtInRangeEnd: Date?

    var builtInDateRange: ClosedRange<Date>? {
        get {
            guard let start = builtInRangeStart, let end = builtInRangeEnd, start <= end else { return nil }
            return start ... end
        }
        set {
            let calendar = TransactionDate.calendar
            builtInRangeStart = newValue.map { calendar.startOfDay(for: $0.lowerBound) }
            builtInRangeEnd = newValue.map { calendar.startOfDay(for: $0.upperBound) }
        }
    }

    init(_ builtIn: BuiltInDashboardWidget) {
        id = builtIn.id
    }

    init(_ definition: DashboardWidgetDefinition) throws {
        id = definition.id.uuidString
        customDefinition = try JSONEncoder().encode(definition)
    }

    func update(_ definition: DashboardWidgetDefinition) throws {
        guard id == definition.id.uuidString, customDefinition != nil
        else { throw DashboardWidgetLibraryError.invalidWidget }

        customDefinition = try JSONEncoder().encode(definition)
    }

    var widget: DashboardWidget? {
        if let builtIn = BuiltInDashboardWidget.allCases.first(where: { $0.id == id }) {
            return .builtIn(builtIn, dateRange: builtInDateRange)
        }

        guard let customDefinition,
              let definition = try? JSONDecoder().decode(DashboardWidgetDefinition.self, from: customDefinition)
        else { return nil }

        return .custom(definition)
    }

    static func installBuiltIns(in context: ModelContext) throws {
        let existingIDs = Set(try context.fetch(FetchDescriptor<DashboardWidgetRecord>()).map(\.id))
        for (position, widget) in BuiltInDashboardWidget.allCases.enumerated() where !existingIDs.contains(widget.id) {
            context.insert(DashboardWidgetRecord(widget))

            // Seed the initial dashboard once. A later launch must respect removed placements.
            if existingIDs.isEmpty {
                context.insert(DashboardWidgetPlacement(widgetID: widget.id, position: position))
            }
        }

        let retiredWidgetID = "built-in.categoryAverages"
        if existingIDs.contains(retiredWidgetID) {
            let placements = try context.fetch(FetchDescriptor<DashboardWidgetPlacement>())
            if let retiredPlacement = placements.first(where: { $0.widgetID == retiredWidgetID }) {
                let spendingWidgetID = BuiltInDashboardWidget.spendingByCategory.id
                if placements.contains(where: { $0.widgetID == spendingWidgetID }) {
                    context.delete(retiredPlacement)
                } else {
                    retiredPlacement.widgetID = spendingWidgetID
                }
            }
        }

        if context.hasChanges {
            try context.save()
        }
    }
}

enum DashboardWidgetLibraryError: Error {
    case invalidWidget
}

@Model
final class DashboardWidgetPlacement {
    @Attribute(.unique) var widgetID: String
    var position: Int

    init(widgetID: String, position: Int) {
        self.widgetID = widgetID
        self.position = position
    }
}
