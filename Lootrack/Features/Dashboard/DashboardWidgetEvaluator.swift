import Foundation

nonisolated struct DashboardWidgetChartPoint: Identifiable, Hashable, Sendable {
    let date: Date
    let amount: Int

    var id: Date {
        date
    }
}

nonisolated enum DashboardWidgetResult: Hashable, Sendable {
    case numeric(Int)
    case chart([DashboardWidgetChartPoint], overallValue: Int? = nil)
}

nonisolated struct DashboardWidgetEvaluator {
    private let valueEvaluator: WidgetValueEvaluator

    init(currency: Currency) {
        valueEvaluator = WidgetValueEvaluator(currency: currency)
    }

    func evaluate(_ widget: DashboardWidgetDefinition, transactions: [Transaction], calendar: Calendar = TransactionDate.calendar, now: Date = TransactionDate.today()) -> DashboardWidgetResult {
        switch widget.type {
        case .numeric:
            return .numeric(evaluateScalar(widget, transactions: transactions, calendar: calendar, now: now))

        case .chart:
            let points = evaluateChart(widget, transactions: transactions, calendar: calendar, now: now)
            let overallValue = widget.showOverallValue == true
                ? evaluateScalar(widget, transactions: transactions, calendar: calendar, now: now)
                : nil
            return .chart(points, overallValue: overallValue)
        }
    }

    private func evaluateScalar(_ widget: DashboardWidgetDefinition, transactions: [Transaction], calendar: Calendar, now: Date) -> Int {
        let primary = valueEvaluator.evaluate(widget.primaryValue, transactions: transactions, calendar: calendar, now: now)

        return widget.additionalValues.reduce(primary) { result, term in
            let amount = valueEvaluator.evaluate(term.value, transactions: transactions, calendar: calendar, now: now)

            switch term.operation {
            case .add:
                return result + amount
            case .subtract:
                return result - amount
            }
        }
    }

    private func evaluateChart(_ widget: DashboardWidgetDefinition, transactions: [Transaction], calendar: Calendar, now: Date) -> [DashboardWidgetChartPoint] {
        guard let grouping = widget.grouping else {
            return []
        }

        let candidates = transactions.filter { transaction in
            if valueEvaluator.matches(transaction, filter: widget.primaryValue.filter, calendar: calendar, now: now) {
                return true
            }

            return widget.additionalValues.contains { term in
                valueEvaluator.matches(transaction, filter: term.value.filter, calendar: calendar, now: now)
            }
        }

        let groups = Dictionary(grouping: candidates) { transaction in
            groupStart(for: transaction.occurredOn, grouping: grouping, calendar: calendar)
        }

        return groups.keys.sorted().map { date in
            DashboardWidgetChartPoint(
                date: date,
                amount: evaluateScalar(widget, transactions: groups[date] ?? [], calendar: calendar, now: now)
            )
        }
    }

    private func groupStart(for date: Date, grouping: WidgetGrouping, calendar: Calendar) -> Date {
        switch grouping {
        case .day:
            return calendar.startOfDay(for: date)
        case .week:
            return calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        case .month:
            return calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
        case .year:
            return calendar.dateInterval(of: .year, for: date)?.start ?? calendar.startOfDay(for: date)
        }
    }
}
