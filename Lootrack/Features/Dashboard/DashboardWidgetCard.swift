import Charts
import SwiftUI

struct DashboardWidgetCard: View {
    @Environment(AppSettings.self)
    private var settings

    @Environment(\.locale) private var locale
    
    let widget: DashboardWidgetDefinition
    let result: DashboardWidgetResult
    let currency: Currency
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text(widget.title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)

                if let description = widget.description, !description.isEmpty {
                    Text(description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            
            widgetContent
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
        .background(.thinMaterial, in: .rect(cornerRadius: 20))
    }
    
    @ViewBuilder
    private var widgetContent: some View {
        switch result {
        case .numeric(let amount):
            Spacer(minLength: 0)
            
            Text(settings.formattedAmount(amount, currency: currency))
                .font(.title2)
                .fontWeight(.bold)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            
        case .chart(let points):
            Text(settings.formattedAmount(points.last?.amount ?? 0, currency: currency))
                .font(.title2)
                .fontWeight(.bold)
                .monospacedDigit()
            
            chart(points)
        }
    }

    @ViewBuilder
    private func chart(_ points: [DashboardWidgetChartPoint]) -> some View {
        if let first = points.first, let last = points.last {
            let calendar = TransactionDate.calendar
            let domainEnd = calendar.dateInterval(of: chartUnit, for: last.date)?.end
                ?? last.date.addingTimeInterval(86_400)
            let visiblePeriodCount = 4
            let recentStart = calendar.date(byAdding: chartUnit,
                                            value: -(visiblePeriodCount - 1),
                                            to: last.date) ?? first.date
            let visibleStart = max(first.date, recentStart)

            Chart(points) { point in
                switch widget.chartStyle ?? .line {
                case .candlesticks:
                    BarMark(
                        x: .value("Period", point.date, unit: chartUnit, calendar: calendar),
                        y: .value("Value", currency.majorUnits(for: point.amount))
                    )
                    .foregroundStyle(Color.accentColor)
                    .cornerRadius(3)
                    .accessibilityValue(Text(settings.formattedAmount(point.amount, currency: currency)))

                case .line:
                    LineMark(
                        x: .value("Period", point.date, unit: chartUnit, calendar: calendar),
                        y: .value("Value", currency.majorUnits(for: point.amount))
                    )
                    .foregroundStyle(Color.accentColor)
                    .interpolationMethod(.catmullRom)
                    .accessibilityValue(Text(settings.formattedAmount(point.amount, currency: currency)))

                    if points.count == 1 {
                        PointMark(
                            x: .value("Period", point.date, unit: chartUnit, calendar: calendar),
                            y: .value("Value", currency.majorUnits(for: point.amount))
                        )
                        .foregroundStyle(Color.accentColor)
                    }
                }
            }
            .chartXScale(domain: first.date ... domainEnd, range: .plotDimension(padding: 0))
            .chartScrollableAxes(visibleStart > first.date ? .horizontal : [])
            .chartXVisibleDomain(length: domainEnd.timeIntervalSince(visibleStart))
            .chartScrollPosition(initialX: visibleStart)
            .chartXAxis {
                AxisMarks(values: points.map(\.date)) {
                    AxisValueLabel(format: axisDateFormat, centered: true)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) {
                    AxisGridLine()
                    AxisValueLabel(format: Decimal.FormatStyle.Currency(code: currency.code)
                        .precision(.fractionLength(0 ... currency.fractionDigits))
                        .locale(settings.resolvedLocale))
                }
            }
            .environment(\.calendar, calendar)
            .environment(\.timeZone, calendar.timeZone)
            .frame(height: 146)
            .id(ChartViewport(grouping: widget.grouping,
                              first: first.date,
                              last: last.date,
                              currencyCode: currency.code))
        } else {
            Text("No matching transactions.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 146, alignment: .leading)
        }
    }

    private var axisDateFormat: Date.FormatStyle {
        var style: Date.FormatStyle

        switch widget.grouping ?? .month {
        case .day, .week:
            style = .dateTime.day().month(.abbreviated)
        case .month:
            style = .dateTime.month(.abbreviated).year(.twoDigits)
        case .year:
            style = .dateTime.year()
        }

        style.locale = locale
        style.timeZone = TransactionDate.timeZone
        style.calendar = TransactionDate.calendar
        return style
    }

    private var chartUnit: Calendar.Component {
        switch widget.grouping ?? .month {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }

    private var minimumHeight: CGFloat {
        switch widget.type {
        case .numeric:
            125
        case .chart:
            210
        }
    }
}

private struct ChartViewport: Hashable {
    let grouping: WidgetGrouping?
    let first: Date
    let last: Date
    let currencyCode: String
}
