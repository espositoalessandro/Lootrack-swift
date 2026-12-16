import Charts
import SwiftUI

struct BuiltInDashboardWidgetCard: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.locale) private var locale
    @State private var showAllCategories = false
    @State private var selectedBalanceMonth: Date?

    let widget: BuiltInDashboardWidget
    let activity: DashboardActivity

    var body: some View {
        Group {
            switch widget {
            case .monthlyNet:
                monthCard { month in monthlyNet(for: month) }
            case .spendingByCategory:
                monthCard { month in spendingByCategory(for: month) }
            case .monthlyBalanceTrend:
                staticCard { balanceTrend }
            case .monthlyAverages:
                staticCard { monthlyAverages }
            }
        }
        .background(.thinMaterial, in: .rect(cornerRadius: 20))
        .onChange(of: activity.currency) { _, _ in
            selectedBalanceMonth = nil
        }
        .onChange(of: activity.dateRange) { _, _ in
            selectedBalanceMonth = nil
        }
    }

    private var heading: some View {
        Label {
            Text(widget.title)
        } icon: {
            Image(systemName: widget.symbol)
                .foregroundStyle(.tint)
        }
        .font(.headline)
        .accessibilityAddTraits(.isHeader)
    }

    private func monthCard<Content: View>(@ViewBuilder content: @escaping (Date) -> Content) -> some View {
        MonthNavigableWidget(
            calendar: TransactionDate.calendar,
            availableMonths: activity.firstMonth ... activity.lastMonth,
            defaultMonth: activity.currentMonth,
            dateRange: activity.dateRange,
            header: { heading },
            content: content
        )
    }

    private func staticCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                if let dateRange = activity.dateRange {
                    HStack(spacing: 12) {
                        heading
                            .frame(maxWidth: .infinity, alignment: .leading)
                        WidgetDateRangeIcon()
                    }
                    WidgetDateRangeCaption(range: dateRange)
                } else {
                    heading
                }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var monthFormat: Date.FormatStyle {
        var style = Date.FormatStyle.dateTime.month(.wide).year().locale(locale)
        style.timeZone = TransactionDate.timeZone
        style.calendar = TransactionDate.calendar
        return style
    }

    private func monthlyNet(for month: Date) -> some View {
        let totals = activity.totals(for: month)

        return VStack(alignment: .leading, spacing: 12) {
            if activity.hasTransactions(in: month) {
                headlineNet(totals.net)
                    .accessibilityLabel(Text("Net"))
                    .accessibilityValue(Text(formattedNet(totals.net)))
                Divider()
                metric("Income", amount: totals.income)
                metric("Expenses", amount: totals.expenses)
            } else {
                emptyMessage("No transactions this month.")
            }
        }
    }

    private func spendingByCategory(for month: Date) -> some View {
        let rows = activity.spendingByCategory(in: month)

        return VStack(alignment: .leading, spacing: 12) {
            if rows.isEmpty {
                emptyMessage("No expenses this month.")
            } else {
                let total = activity.totals(for: month).expenses
                metric("Total Expenses", amount: total)
                    .fontWeight(.semibold)
                Divider()
                categoryRows(rows, total: total)
            }
        }
    }

    private var balanceTrend: some View {
        VStack(alignment: .leading, spacing: 10) {
            if activity.loggedMonthCount == 0 {
                emptyMessage(activity.dateRange == nil
                             ? "Add transactions to see your balance trend."
                             : "No transactions in this date range.")
            } else {
                Text("Balance across months")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                headlineNet(activity.totals.net)
                monthlyNetChart(activity.trendMonths)
            }
        }
    }

    private func monthlyNetChart(_ months: [Date]) -> some View {
        let calendar = TransactionDate.calendar
        let visibleMonthCount = 6
        let visibleStart = months.suffix(visibleMonthCount).first ?? activity.firstMonth
        let domainEnd = calendar.dateInterval(of: .month, for: activity.lastMonth)?.end ?? activity.lastMonth
        var axisDate = Date.FormatStyle.dateTime.month(.abbreviated).year(.twoDigits).locale(locale)
        axisDate.timeZone = calendar.timeZone
        axisDate.calendar = calendar
        let selection = Binding<Date?>(
            get: { selectedBalanceMonth },
            set: { date in
                let month = date.flatMap { calendar.dateInterval(of: .month, for: $0)?.start }
                selectedBalanceMonth = month == selectedBalanceMonth ? nil : month
            }
        )

        return Chart(months, id: \.self) { month in
            let net = activity.totals(for: month).net
            BarMark(
                x: .value("Month", month, unit: .month, calendar: calendar),
                y: .value("Net", activity.currency.majorUnits(for: net))
            )
            .foregroundStyle(DashboardNetAmount.color(for: net))
            .cornerRadius(3)
            .accessibilityLabel(Text(month, format: monthFormat))
            .accessibilityValue(Text(formattedNet(net)))
        }
        .chartXScale(domain: activity.firstMonth ... domainEnd, range: .plotDimension(padding: 0))
        .chartScrollableAxes(months.count > visibleMonthCount ? .horizontal : [])
        .chartXVisibleDomain(length: domainEnd.timeIntervalSince(visibleStart))
        .chartScrollPosition(initialX: visibleStart)
        .chartXSelection(value: selection)
        .chartGesture { proxy in
            SpatialTapGesture().onEnded { tap in
                proxy.selectXValue(at: tap.location.x)
            }
        }
        .chartXAxis {
            AxisMarks(values: months) {
                AxisValueLabel(format: axisDate, centered: true)
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) {
                AxisGridLine()
                AxisValueLabel(format: Decimal.FormatStyle.Currency(code: activity.currency.code)
                    .precision(.fractionLength(0 ... activity.currency.fractionDigits))
                    .locale(locale))
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                balanceTooltip(using: proxy, geometry: geometry, calendar: calendar)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .frame(height: 146)
        .accessibilityLabel(Text("Monthly Net"))
        .id(activity.dateRange)
    }

    @ViewBuilder
    private func balanceTooltip(using proxy: ChartProxy, geometry: GeometryProxy, calendar: Calendar) -> some View {
        if let month = selectedBalanceMonth,
           let interval = calendar.dateInterval(of: .month, for: month),
           let plotFrame = proxy.plotFrame,
           let containerFrame = proxy.plotContainerFrame,
           let start = proxy.position(forX: interval.start),
           let end = proxy.position(forX: interval.end) {
            let plot = geometry[plotFrame]
            let viewport = geometry[containerFrame]
            let left = plot.minX + min(start, end)
            let right = plot.minX + max(start, end)
            let net = activity.totals(for: month).net

            if left < viewport.maxX, right > viewport.minX,
               let y = proxy.position(forY: activity.currency.majorUnits(for: net)) {
                BalanceTooltipLayout(viewport: viewport,
                                     barTip: CGPoint(x: (left + right) / 2, y: plot.minY + y),
                                     aboveBar: net >= 0) {
                    Text(formattedNet(net))
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(net == 0 ? Color.white : DashboardNetAmount.color(for: net))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.black, in: Capsule())
                }
            }
        }
    }

    private var monthlyAverages: some View {
        Group {
            if activity.loggedMonthCount == 0 {
                emptyMessage(activity.dateRange == nil
                             ? "Add transactions to see monthly averages."
                             : "No transactions in this date range.")
            } else {
                monthCountLabel
                metric("Income", amount: activity.averageIncome)
                metric("Expenses", amount: activity.averageExpenses)
                Divider()
                LabeledContent("Net") {
                    DashboardNetAmount(amount: activity.averageNet, currency: activity.currency)
                }
                .fontWeight(.semibold)
            }
        }
    }

    private var monthCountLabel: some View {
        Text("Based on \(activity.loggedMonthCount) logged months")
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }

    private func headlineNet(_ amount: Int) -> some View {
        DashboardNetAmount(amount: amount, currency: activity.currency).headline
    }

    private func formattedNet(_ amount: Int) -> String {
        activity.currency.formattedAmount(amount, locale: settings.resolvedLocale, sign: .always(showZero: false))
    }

    private func metric(_ title: LocalizedStringKey, amount: Int) -> some View {
        LabeledContent(title) {
            Text(settings.formattedAmount(amount, currency: activity.currency))
                .monospacedDigit()
        }
    }

    private func emptyMessage(_ message: LocalizedStringKey) -> some View {
        Text(message)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func categoryRows(_ rows: [DashboardActivity.CategorySpending], total: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(showAllCategories ? rows[...] : rows.prefix(4)) { row in
                    categoryRow(row)
                    if total > 0, row.currentAmount > 0 {
                        ProgressView(value: min(Double(row.currentAmount) / Double(total), 1))
                            .padding(.bottom, 4)
                            .accessibilityHidden(true)
                    }
                }
            }
            if rows.count > 4 {
                Button {
                    withAnimation { showAllCategories.toggle() }
                } label: {
                    HStack {
                        if showAllCategories {
                            Text("Fewer Categories")
                        } else {
                            Text("More Categories")
                        }
                        Spacer()
                        Image(systemName: showAllCategories ? "chevron.up" : "chevron.down")
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.subheadline)
                .foregroundStyle(.tint)
            }
        }
    }

    private func categoryRow(_ row: DashboardActivity.CategorySpending) -> some View {
        let average = settings.formattedAmount(row.averageAmount, currency: activity.currency)

        return GridRow {
            Group {
                if let name = row.name {
                    Text(name)
                } else {
                    Text("Uncategorized")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(settings.formattedAmount(row.currentAmount, currency: activity.currency))
                .multilineTextAlignment(.trailing)
                .gridColumnAlignment(.trailing)

            Text("\(average) avg")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .gridColumnAlignment(.trailing)
                .accessibilityLabel(Text("Monthly average \(average)"))
        }
        .font(.subheadline)
        .monospacedDigit()
    }
}

struct DashboardNetAmount: View {
    @Environment(AppSettings.self) private var settings

    let amount: Int
    let currency: Currency
    var showsSignAndColor = true

    var body: some View {
        Text(currency.formattedAmount(
            amount,
            locale: settings.resolvedLocale,
            sign: showsSignAndColor ? .always(showZero: false) : .automatic
        ))
        .monospacedDigit()
        .foregroundStyle(showsSignAndColor ? Self.color(for: amount) : Color.primary)
    }

    var headline: some View {
        self
            .font(.largeTitle.weight(.bold))
            .minimumScaleFactor(0.65)
            .lineLimit(1)
    }

    static func color(for amount: Int) -> Color {
        switch amount.signum() {
        case 1: .green
        case -1: .red
        default: .primary
        }
    }
}

private nonisolated struct BalanceTooltipLayout: Layout {
    let viewport: CGRect
    let barTip: CGPoint
    let aboveBar: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let tooltip = subviews.first else { return }

        let tooltipProposal = ProposedViewSize(viewport.size)
        let size = tooltip.sizeThatFits(tooltipProposal)
        let halfWidth = size.width / 2
        let halfHeight = size.height / 2
        let desiredY = barTip.y + (aboveBar ? -1 : 1) * (halfHeight + 5)
        let x = min(max(barTip.x, viewport.minX + halfWidth), viewport.maxX - halfWidth)
        let y = min(max(desiredY, viewport.minY + halfHeight), viewport.maxY - halfHeight)
        tooltip.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .center, proposal: tooltipProposal)
    }
}
