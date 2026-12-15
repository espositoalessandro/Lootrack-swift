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
            let zoom = min(1, max(0, widget.chartZoom ?? 1))

            // Fit uses exactly the populated groups, even for short series.
            // Wide preserves the original twenty-slot viewport.
            let visibleLength = count + (wideVisibleLength - count) * zoom
            let fullLength = max(count, visibleLength)
            let barWidth = min(8, 8 * wideVisibleLength / visibleLength)

            // Extra space is only needed when the selected density exceeds
            // the number of groups. Keep those short series centered.
            let domainStart = -0.5 - (fullLength - count) / 2
            let domainEnd = domainStart + fullLength
            let visibleStart = domainEnd - visibleLength

            Chart(points.indices, id: \.self) { index in
                let point = points[index]
                let position = Double(index)
                switch widget.chartStyle ?? .line {
                case .candlesticks:
                    BarMark(
                        x: .value("Period", position),
                        y: .value("Value", currency.majorUnits(for: point.amount)),
                        width: .fixed(CGFloat(barWidth))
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
                AxisMarks(values: .automatic(desiredCount: 5)) {
                    // Reserve space for the labels drawn by the chart overlay.
                    AxisValueLabel {
                        Color.clear
                            .frame(width: 1, height: 18)
                            .accessibilityHidden(true)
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
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    periodLabels(points, using: proxy, geometry: geometry, visibleLength: visibleLength)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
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

    @ViewBuilder
    private func periodLabels(_ points: [DashboardWidgetChartPoint],
                              using proxy: ChartProxy,
                              geometry: GeometryProxy,
                              visibleLength: Double) -> some View
    {
        if let plotFrame = proxy.plotFrame {
            let plot = geometry[plotFrame]
            let viewport = geometry[proxy.plotContainerFrame ?? plotFrame]
            let labelWidth: CGFloat = 58
            let labelHeight: CGFloat = 18
            let slotWidth = max(1, viewport.width / CGFloat(visibleLength))
            let stride = max(1, Int(ceil(labelWidth / slotWidth)))

            ZStack(alignment: .topLeading) {
                ForEach(points.indices.filter { (points.count - 1 - $0).isMultiple(of: stride) },
                        id: \.self)
                { index in
                    if let position = proxy.position(forX: Double(index)) {
                        let x = plot.minX + position - viewport.minX

                        if x >= labelWidth / 2, x <= viewport.width - labelWidth / 2 {
                            Text(points[index].date, format: axisDateFormat)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .frame(width: labelWidth, height: labelHeight, alignment: .center)
                                .position(x: x, y: labelHeight / 2)
                        }
                    }
                }
            }
            .frame(width: viewport.width, height: labelHeight, alignment: .topLeading)
            .clipped()
            .position(x: viewport.midX, y: plot.maxY + labelHeight / 2 + 2)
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
