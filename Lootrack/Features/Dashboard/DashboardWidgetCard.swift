import Charts
import SwiftUI

struct DashboardWidgetCard: View {
    @Environment(AppSettings.self)
    private var settings

    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    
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
            chart(points)
        }
    }

    @ViewBuilder
    private func chart(_ points: [DashboardWidgetChartPoint]) -> some View {
        if let first = points.first, let last = points.last {
            let calendar = TransactionDate.calendar
            // The evaluator already omits empty periods. Plot their positions
            // rather than elapsed time so gaps do not take up chart space.
            let wideVisibleLength = 20.0
            let count = Double(points.count)
            let style = widget.chartStyle ?? .line
            let zoom = min(1, max(0, widget.chartZoom ?? style.defaultZoom))

            // Fit uses exactly the populated groups, even for short series.
            // Wide preserves the original twenty-slot viewport.
            let visibleLength = count + (wideVisibleLength - count) * zoom
            let fullLength = max(count, visibleLength)

            // Extra space is only needed when the selected density exceeds
            // the number of groups. Keep those short series centered.
            let domainStart = -0.5 - (fullLength - count) / 2
            let domainEnd = domainStart + fullLength
            let visibleStart = domainEnd - visibleLength

            Chart(points.indices, id: \.self) { index in
                let point = points[index]
                let position = Double(index)
                switch style {
                case .candlesticks:
                    // Each period occupies one x-axis unit. Leave a small gap between marks.
                    let halfWidth = 0.47 - 0.04 * zoom
                    let amount = currency.majorUnits(for: point.amount)
                    RectangleMark(
                        xStart: .value("Period", position - halfWidth),
                        xEnd: .value("Period", position + halfWidth),
                        yStart: .value("Value", min(0, amount)),
                        yEnd: .value("Value", max(0, amount))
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
            .chartScrollableAxes(fullLength > visibleLength ? .horizontal : [])
            .chartXVisibleDomain(length: visibleLength)
            .chartScrollPosition(initialX: visibleStart)
            .chartXAxis {
                AxisMarks(preset: .aligned, values: points.indices.map(Double.init)) { value in
                    if let position = value.as(Double.self), let index = Int(exactly: position), points.indices.contains(index) {
                        let isFirst = index == points.startIndex
                        let isEndpoint = isFirst || index == points.count - 1
                        let edgeDistance = min(position - domainStart, domainEnd - position)
                        // Shift end labels inward only as far as the visible space requires.
                        let anchorInset = min(0.5, edgeDistance / visibleLength * 6)
                        let anchorX = isEndpoint ? (isFirst ? anchorInset : 1 - anchorInset) : 0.5

                        AxisValueLabel(
                            centered: false,
                            anchor: UnitPoint(x: anchorX, y: 0),
                            collisionResolution: .greedy(priority: isEndpoint ? 1 : 0, minimumSpacing: 4),
                            offsetsMarks: false
                        ) {
                            Text(points[index].date, format: axisDateFormat)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading,
                          values: .automatic(desiredCount: dynamicTypeSize.isAccessibilitySize ? 3 : 6))
                {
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
                              visibleLength: visibleLength,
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
    let visibleLength: Double
    let currencyCode: String
}
