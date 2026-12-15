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
            // The evaluator already omits empty periods. Plot their positions
            // rather than elapsed time so gaps do not take up chart space.
            let visiblePeriodCount = min(10, points.count)
            let labelStride = visiblePeriodCount > 5 ? 2 : 1
            let labeledPositions = points.indices.filter {
                (points.count - 1 - $0).isMultiple(of: labelStride)
            }.map { Double($0) }
            let domainStart = -0.5
            let domainEnd = Double(points.count) - 0.5
            let visibleStart = Double(points.count - visiblePeriodCount) - 0.5

            Chart(points.indices, id: \.self) { index in
                let point = points[index]
                let position = Double(index)
                switch widget.chartStyle ?? .line {
                case .candlesticks:
                    BarMark(
                        x: .value("Period", position),
                        y: .value("Value", currency.majorUnits(for: point.amount)),
                        width: .fixed(8)
                    )
                    .foregroundStyle(Color.accentColor)
                    .cornerRadius(2)
                    .accessibilityLabel(Text(point.date, format: axisDateFormat))
                    .accessibilityValue(Text(settings.formattedAmount(point.amount, currency: currency)))

                case .line:
                    LineMark(
                        x: .value("Period", position),
                        y: .value("Value", currency.majorUnits(for: point.amount))
                    )
                    .foregroundStyle(Color.accentColor)
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                    .accessibilityLabel(Text(point.date, format: axisDateFormat))
                    .accessibilityValue(Text(settings.formattedAmount(point.amount, currency: currency)))

                    if points.count == 1 {
                        PointMark(
                            x: .value("Period", position),
                            y: .value("Value", currency.majorUnits(for: point.amount))
                        )
                        .foregroundStyle(Color.accentColor)
                        .symbolSize(16)
                    }
                }
            }
            .chartXScale(domain: domainStart ... domainEnd, range: .plotDimension(padding: 0))
            .chartScrollableAxes(points.count > visiblePeriodCount ? .horizontal : [])
            .chartXVisibleDomain(length: Double(visiblePeriodCount))
            .chartScrollPosition(initialX: visibleStart)
            .chartXAxis {
                AxisMarks(values: labeledPositions) { value in
                    if let position = value.as(Double.self),
                       let index = Int(exactly: position),
                       points.indices.contains(index)
                    {
                        AxisValueLabel(centered: false,
                                       anchor: .top,
                                       offsetsMarks: false)
                        {
                            Text(points[index].date, format: axisDateFormat)
                        }
                    }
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
                              count: points.count,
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
    let count: Int
    let currencyCode: String
}
