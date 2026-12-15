import Charts
import SwiftUI

struct DashboardWidgetCard: View {
    @Environment(AppSettings.self)
    private var settings
    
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
            
            Chart(points) { point in
                switch widget.chartStyle ?? .line {
                case .candlesticks:
                    BarMark(
                        x: .value("Period", point.date, unit: chartUnit, calendar: TransactionDate.calendar),
                        y: .value("Value", currency.majorUnits(for: point.amount))
                    )
                    .foregroundStyle(Color.accentColor)
                    .cornerRadius(3)
                    .accessibilityValue(Text(settings.formattedAmount(point.amount, currency: currency)))

                case .line:
                    LineMark(
                        x: .value("Period", point.date),
                        y: .value("Value", currency.majorUnits(for: point.amount))
                    )
                    .foregroundStyle(Color.accentColor)
                    .interpolationMethod(.catmullRom)
                    .accessibilityValue(Text(settings.formattedAmount(point.amount, currency: currency)))
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 110)
            .environment(\.timeZone,
                         TransactionDate.timeZone)
        }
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
