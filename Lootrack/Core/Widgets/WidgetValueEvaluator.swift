import Foundation

nonisolated struct WidgetValueEvaluator {
    let currency: Currency

    func evaluate(
        _ value: WidgetValue,
        transactions: [Transaction],
        calendar: Calendar = TransactionDate.calendar,
        now: Date = TransactionDate.today()
    ) -> Int {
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
        
        if !filter.categoryIds.isEmpty, transaction.categoryId.map(filter.categoryIds.contains) != true {
            return false
        }
        
        if !filter.subcategoryIds.isEmpty, transaction.subcategoryId.map(filter.subcategoryIds.contains) != true {
            return false
        }
        
        if !filter.tags.isEmpty,
           !transaction.tags.contains(where: { tag in
               filter.tags.contains { tag.caseInsensitiveCompare($0) == .orderedSame }
           })
        {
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
            let sum = amounts.reduce(Int128.zero) { $0 + Int128($1) }
            return roundedAverage(sum: sum, count: amounts.count)
            
        case .median:
            let sortedAmounts = amounts.sorted()
            let middle = sortedAmounts.count / 2
            
            if sortedAmounts.count.isMultiple(of: 2) {
                let sum = Int128(sortedAmounts[middle - 1]) + Int128(sortedAmounts[middle])
                return roundedAverage(sum: sum, count: 2)
            }
            
            return sortedAmounts[middle]
            
        case .minimum:
            return amounts.min() ?? 0
            
        case .maximum:
            return amounts.max() ?? 0
        }
    }

    private func roundedAverage(sum: Int128, count: Int) -> Int {
        // Integer division truncates toward zero. Offset by half the divisor to round ties away from zero.
        let divisor = Int128(count)
        let half = divisor / 2
        return Int((sum < 0 ? sum - half : sum + half) / divisor)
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
