import Foundation

nonisolated struct WidgetValueEvaluator {
    let currency: Currency

    func evaluate(_ value: WidgetValue, transactions: [Transaction], calendar: Calendar = TransactionDate.calendar, now: Date = TransactionDate.today()) -> Int {
        let transactions = transactions.filter { matches($0, filter: value.filter, calendar: calendar, now: now) }
        return aggregate(transactions, using: value.aggregation)
    }
    
    func matches(_ transaction: Transaction, filter: WidgetFilter, calendar: Calendar = TransactionDate.calendar, now: Date = TransactionDate.today()) -> Bool {
        guard transaction.deletedAt == nil, transaction.currencyCode == currency.code else {
            return false
        }
        
        if let transactionType = filter.transactionType, transaction.type != transactionType {
            return false
        }
        
        // Limits are currency-independent amounts in major units.
        if let minimumAmount = filter.minimumAmount,
           currency.majorUnits(for: transaction.amount) < minimumAmount {
            return false
        }
        
        if let maximumAmount = filter.maximumAmount,
           currency.majorUnits(for: transaction.amount) > maximumAmount {
            return false
        }
        
        if let categoryId = filter.categoryId, transaction.categoryId != categoryId {
            return false
        }
        
        if let subcategoryId = filter.subcategoryId, transaction.subcategoryId != subcategoryId {
            return false
        }
        
        if let tag = filter.tag, !transaction.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
            return false
        }
        
        return contains(transaction.occurredOn, in: filter.timeRange, calendar: calendar, now: now)
    }
    
    private func aggregate(_ transactions: [Transaction], using aggregation: WidgetAggregation) -> Int {
        let amounts = transactions.map(\.amount)
        
        guard !amounts.isEmpty else {
            return 0
        }
        
        switch aggregation {
        case .total:
            return amounts.reduce(0, +)
            
        case .mean:
            return Int((Double(amounts.reduce(0, +)) / Double(amounts.count)).rounded())
            
        case .median:
            let sortedAmounts = amounts.sorted()
            let middle = sortedAmounts.count / 2
            
            if sortedAmounts.count.isMultiple(of: 2) {
                return Int(((Double(sortedAmounts[middle - 1]) + Double(sortedAmounts[middle])) / 2).rounded())
            }
            
            return sortedAmounts[middle]
            
        case .minimum:
            return amounts.min() ?? 0
            
        case .maximum:
            return amounts.max() ?? 0
        }
    }
    
    private func contains(_ date: Date, in range: WidgetTimeRange, calendar: Calendar, now: Date) -> Bool {
        switch range {
        case .allTime:
            return true
            
        case .currentWeek:
            return contains(date, in: calendar.dateInterval(of: .weekOfYear, for: now))
            
        case .currentMonth:
            return contains(date, in: calendar.dateInterval(of: .month, for: now))
            
        case .currentYear:
            return contains(date, in: calendar.dateInterval(of: .year, for: now))
            
        case .custom(let start, let end):
            let start = calendar.startOfDay(for: start)
            
            guard let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end)) else {
                return false
            }
            
            return date >= start && date < end
        }
    }
    private func contains(_ date: Date, in interval: DateInterval?) -> Bool {
        guard let interval else { return false }
        return date >= interval.start && date < interval.end
    }
}
