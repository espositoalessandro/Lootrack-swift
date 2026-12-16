import Charts
import SwiftUI
import UIKit

struct DashboardWidgetCard: View {
    @Environment(AppSettings.self)
    private var settings

    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption2) private var extraDateLabelHeight: CGFloat = 14
    @ScaledMetric(relativeTo: .caption2) private var dateLabelFontSize: CGFloat = 11
    @State private var plotWidth: CGFloat = 0
    @State private var zeroPosition: CGFloat?
    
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
            
            DashboardNetAmount(
                amount: amount,
                currency: currency,
                showsSignAndColor: widget.showSignedOverallValue == true
            )
            .font(.title2.weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            
        case .chart(let points, let overallValue):
            VStack(alignment: .leading, spacing: 10) {
                if let overallValue {
                    DashboardNetAmount(
                        amount: overallValue,
                        currency: currency,
                        showsSignAndColor: widget.showSignedOverallValue == true
                    )
                    .headline
                }
                chart(points)
            }
        }
    }

    @ViewBuilder
    private func chart(_ points: [DashboardWidgetChartPoint]) -> some View {
        if let first = points.first, let last = points.last {
            let calendar = TransactionDate.calendar
            // The evaluator already omits empty periods. Plot their positions
            // rather than elapsed time so gaps do not take up chart space.
            let count = Double(points.count)
            let style = widget.chartStyle ?? .line
            let lineStyle = style == .line ? lineColor(for: points) : AnyShapeStyle(Color.accentColor)
            let zoom = count > 1 ? min(1, max(0, widget.chartZoom ?? style.defaultZoom)) : 0

            // Wide shows up to half the periods, capped at twenty, with room for at least one.
            let wideVisibleLength = max(1, min(20, count / 2))
            let visibleLength = count + (wideVisibleLength - count) * zoom
            let isScrollable = count > visibleLength

            let domainStart = -0.5
            let domainEnd = count - 0.5
            let visibleStart = domainEnd - visibleLength
            let dateLabels = points.map { dateLabelText(for: $0.date) }
            let dateMarks = dateMarks(for: dateLabels, domain: domainStart ... domainEnd, visibleLength: visibleLength)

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
                    .foregroundStyle(graphColor(for: point.amount))
                    .cornerRadius(2)
                    .accessibilityLabel(Text(point.date, format: axisDateFormat))
                    .accessibilityValue(Text(settings.formattedAmount(point.amount, currency: currency)))

                case .line:
                    LineMark(
                        x: .value("Period", position),
                        y: .value("Value", currency.majorUnits(for: point.amount))
                    )
                    .foregroundStyle(lineStyle)
                    .alignsMarkStylesWithPlotArea()
                    .interpolationMethod(.linear)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                    .accessibilityLabel(Text(point.date, format: axisDateFormat))
                    .accessibilityValue(Text(settings.formattedAmount(point.amount, currency: currency)))

                    if points.count == 1 {
                        PointMark(
                            x: .value("Period", position),
                            y: .value("Value", currency.majorUnits(for: point.amount))
                        )
                        .foregroundStyle(graphColor(for: point.amount))
                        .symbolSize(16)
                    }
                }
            }
            .chartXScale(domain: domainStart ... domainEnd, range: .plotDimension(padding: 0))
            .chartScrollableAxes(isScrollable ? .horizontal : [])
            .chartXVisibleDomain(length: visibleLength)
            .chartScrollPosition(initialX: visibleStart)
            .chartXAxis {
                AxisMarks(preset: .aligned, values: dateMarks.keys.sorted()) { value in
                    if let position = value.as(Double.self),
                       let index = dateMarks[position] ?? dateMarks.first(where: { abs($0.key - position) < 0.000_1 })?.value
                    {
                        AxisValueLabel(centered: false, anchor: .top, collisionResolution: .disabled, offsetsMarks: false) {
                            Text(verbatim: dateLabels[index])
                                .font(.system(size: dateLabelFontSize))
                                .multilineTextAlignment(.center)
                                .accessibilityLabel(Text(points[index].date, format: axisDateFormat))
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
            .chartOverlay { proxy in
                Color.clear
                    .onGeometryChange(for: CGFloat.self) { geometry in
                        (proxy.plotContainerFrame ?? proxy.plotFrame).map { geometry[$0].width } ?? 0
                    } action: { width in
                        plotWidth = width
                    }
                    .onGeometryChange(for: CGFloat?.self) { geometry in
                        guard let frame = proxy.plotFrame,
                              let zero = proxy.position(forY: Decimal.zero),
                              geometry[frame].height > 0 else { return nil }
                        return min(1, max(0, zero / geometry[frame].height))
                    } action: { position in
                        zeroPosition = position
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .environment(\.calendar, calendar)
            .environment(\.timeZone, calendar.timeZone)
            .frame(height: 146 + (usesStackedDates ? extraDateLabelHeight : 0))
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

    private func graphColor(for amount: Int) -> Color {
        widget.colorGraphBySign == true ? DashboardNetAmount.color(for: amount) : .accentColor
    }

    private func lineColor(for points: [DashboardWidgetChartPoint]) -> AnyShapeStyle {
        guard widget.colorGraphBySign == true else { return AnyShapeStyle(Color.accentColor) }
        let hasPositive = points.contains { $0.amount > 0 }
        let hasNegative = points.contains { $0.amount < 0 }
        guard hasPositive, hasNegative else {
            return AnyShapeStyle(hasPositive ? Color.green : hasNegative ? Color.red : Color.primary)
        }
        guard let zeroPosition else { return AnyShapeStyle(Color.primary) }
        return AnyShapeStyle(LinearGradient(stops: [
            .init(color: .green, location: 0),
            .init(color: .green, location: zeroPosition),
            .init(color: .red, location: zeroPosition),
            .init(color: .red, location: 1)
        ], startPoint: .top, endPoint: .bottom))
    }

    private func dateMarks(for labels: [String], domain: ClosedRange<Double>, visibleLength: Double) -> [Double: Int] {
        guard plotWidth > 0 else { return [:] }

        let font = UIFont.systemFont(ofSize: dateLabelFontSize)
        let lines = Set(labels.flatMap { $0.split(separator: "\n") })
        let width = lines.map { (String($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let unitsPerPoint = visibleLength / Double(plotWidth)
        let spacing = Double(ceil(width) + 4) * unitsPerPoint
        let edgeInset = spacing / 2
        let lastIndex = labels.count - 1
        let first = max(0, domain.lowerBound + edgeInset)
        let last = min(Double(lastIndex), domain.upperBound - edgeInset)
        guard last - first >= spacing else { return [Double(lastIndex): lastIndex] }

        // Keep the end dates readable at the scroll limits. Interior labels sit on data points.
        var marks = [first: 0, last: lastIndex]
        let interiorStart = (first + spacing).rounded(.up)
        let interiorEnd = (last - spacing).rounded(.down)
        guard interiorStart <= interiorEnd else { return marks }

        let distance = interiorEnd - interiorStart
        let intervals = Int(distance / max(1, spacing.rounded(.up)))
        for offset in 0 ... intervals {
            let fraction = intervals == 0 ? 0.5 : Double(offset) / Double(intervals)
            let position = interiorStart + fraction * distance
            let index = Int(position.rounded())
            marks[Double(index)] = index
        }
        return marks
    }

    private func dateLabelText(for date: Date) -> String {
        guard usesStackedDates else { return date.formatted(axisDateFormat) }
        let month = date.formatted(localizedDateFormat.month(.abbreviated)).uppercased(with: locale)
        let day = date.formatted(localizedDateFormat.day())
        return "\(month)\n\(day)"
    }

    private var usesStackedDates: Bool {
        widget.grouping == .day || widget.grouping == .week
    }

    private var localizedDateFormat: Date.FormatStyle {
        Date.FormatStyle(locale: locale,
                         calendar: TransactionDate.calendar,
                         timeZone: TransactionDate.timeZone)
    }

    private var axisDateFormat: Date.FormatStyle {
        switch widget.grouping ?? .month {
        case .day, .week:
            localizedDateFormat.day().month(.abbreviated)
        case .month:
            localizedDateFormat.month(.abbreviated).year(.twoDigits)
        case .year:
            localizedDateFormat.year()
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
    let count: Int
    let visibleLength: Double
    let currencyCode: String
}
