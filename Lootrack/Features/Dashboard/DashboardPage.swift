import CoreTransferable
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct Dashboard: View {
    @Environment(SyncCoordinator.self) private var syncCoordinator
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    @Query(TransactionQueries.active) private var transactions: [Transaction]
    @Query(CategoryQueries.activeByName) private var categories: [Category]
    @Query private var records: [DashboardWidgetRecord]
    @Query(sort: \DashboardWidgetPlacement.position) private var placements: [DashboardWidgetPlacement]

    @State private var today = TransactionDate.today()
    @State private var selectedCurrencyCode = Currency.euro.code
    @State private var isWidgetPickerPresented = false
    @State private var showSaveError = false
    @State private var pendingWidgetEditor: WidgetEditorDestination?
    @State private var widgetEditor: WidgetEditorDestination?
    @State private var widgetToDelete: DashboardWidgetDefinition?
    @State private var showDeleteConfirmation = false
    @State private var dateRangeWidget: BuiltInDashboardWidget?

    var body: some View {
        let library = records.compactMap(\.widget)
        let widgetsByID = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
        let widgets = placements.compactMap { widgetsByID[$0.widgetID] }
        let currencies = Set(transactions.map(\.currencyCode)).sorted().compactMap(Currency.init(code:))
        let currency = currencies.first { $0.code == selectedCurrencyCode } ?? currencies.first ?? .euro
        let activity = DashboardActivity(transactions: transactions, categories: categories, currency: currency, now: today)

        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                dashboardTitle(currency: currency, currencies: currencies)

                if widgets.isEmpty {
                    ContentUnavailableView {
                        Label("No Dashboard Widgets", systemImage: "rectangle.3.group")
                    } actions: {
                        Button("Add Widget") {
                            isWidgetPickerPresented = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 40)
                } else {
                    DashboardGridLayout(spans: widgets.map(\.width.rawValue)) {
                        ForEach(widgets) { widget in
                            card(for: widget, activity: activity)
                                .contextMenu {
                                    switch widget {
                                    case .builtIn(let builtIn, _):
                                        Button {
                                            dateRangeWidget = builtIn
                                        } label: {
                                            Label("Custom Data Range", systemImage: "calendar")
                                        }
                                    case .custom(let definition):
                                        Button {
                                            widgetEditor = .edit(definition)
                                        } label: {
                                            Label("Edit Widget", systemImage: "pencil")
                                        }
                                    }

                                    Button {
                                        removeWidget(widget)
                                    } label: {
                                        Label("Remove from Dashboard", systemImage: "minus.circle")
                                    }

                                    if case .custom(let definition) = widget {
                                        Button(role: .destructive) {
                                            widgetToDelete = definition
                                            showDeleteConfirmation = true
                                        } label: {
                                            Label("Delete Widget", systemImage: "trash")
                                        }
                                    }
                                }
                                .draggable(DashboardWidgetDrag(widgetID: widget.id))
                                .dropDestination(for: DashboardWidgetDrag.self) { items, _ in
                                    if let source = items.first {
                                        moveWidget(source.widgetID, to: widget.id)
                                    }
                                }
                        }
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
        .syncRefreshable(using: syncCoordinator)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isWidgetPickerPresented = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add Widget")
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                today = TransactionDate.today()
            }
        }
        .sheet(isPresented: $isWidgetPickerPresented, onDismiss: {
            widgetEditor = pendingWidgetEditor
            pendingWidgetEditor = nil
        }) {
            let placedIDs = Set(placements.map(\.widgetID))
            AddDashboardWidgetSheet(
                widgets: library.filter { !placedIDs.contains($0.id) },
                transactions: transactions,
                currency: currency,
                onAdd: addWidget,
                onCreateNumeric: {
                    pendingWidgetEditor = .create(.numeric)
                    isWidgetPickerPresented = false
                },
                onCreateChart: {
                    pendingWidgetEditor = .create(.chart)
                    isWidgetPickerPresented = false
                },
                onEdit: { definition in
                    pendingWidgetEditor = .edit(definition)
                    isWidgetPickerPresented = false
                },
                onDelete: deleteWidget
            )
        }
        .navigationDestination(item: $widgetEditor) { destination in
            switch destination {
            case .create(let type):
                WidgetCreationPage(type: type, currency: currency)
            case .edit(let definition):
                WidgetCreationPage(widget: definition, currency: currency)
            }
        }
        .sheet(item: $dateRangeWidget) { widget in
            let dateRange = records.first { $0.id == widget.id }?.builtInDateRange
            BuiltInWidgetDateRangeSheet(dateRange: dateRange ?? defaultDateRange) { range in
                try updateDateRange(range, for: widget)
            }
        }
        .confirmationDialog("Delete Widget?",
                            isPresented: $showDeleteConfirmation,
                            titleVisibility: .visible,
                            presenting: widgetToDelete)
        { definition in
            Button("Delete Widget", role: .destructive) {
                do {
                    try deleteWidget(definition)
                } catch {
                    showSaveError = true
                }
            }

            Button("Cancel", role: .cancel) {}
        } message: { definition in
            Text("“\(definition.title)” will be permanently deleted from the widget library and dashboard. Your transactions will not be affected.")
        }
        .alert("Dashboard Change Failed", isPresented: $showSaveError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The dashboard change could not be saved. Try again.")
        }
    }

    private func dashboardTitle(currency: Currency, currencies: [Currency]) -> some View {
        HStack(spacing: 10) {
            Text("Dashboard")
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)

            Menu {
                Picker("Currency", selection: Binding(get: { currency.code }, set: { selectedCurrencyCode = $0 })) {
                    ForEach(currencies.isEmpty ? [currency] : currencies, id: \.code) { option in
                        Text(option.code).tag(option.code)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(currency.code)
                    Image(systemName: "chevron.down")
                        .imageScale(.small)
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize()
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.quaternary, in: Capsule())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Currency")
            .accessibilityValue(Text(currency.code))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func card(for widget: DashboardWidget, activity: DashboardActivity) -> some View {
        switch widget {
        case .builtIn(let builtIn, let dateRange):
            let rangedActivity = dateRange.map {
                DashboardActivity(transactions: transactions, categories: categories, currency: activity.currency,
                                  now: today, dateRange: $0)
            } ?? activity
            BuiltInDashboardWidgetCard(widget: builtIn, activity: rangedActivity)
        case .custom(let definition):
            let evaluator = DashboardWidgetEvaluator(currency: activity.currency)
            DashboardWidgetCard(widget: definition,
                                result: evaluator.evaluate(definition, transactions: transactions, now: today),
                                currency: activity.currency)
        }
    }

    private var defaultDateRange: ClosedRange<Date> {
        let dates = transactions.map(\.occurredOn)
        return min(dates.min() ?? today, today) ... max(dates.max() ?? today, today)
    }

    private func updateDateRange(_ range: ClosedRange<Date>?, for widget: BuiltInDashboardWidget) throws {
        guard let record = records.first(where: { $0.id == widget.id }) else {
            throw DashboardWidgetLibraryError.invalidWidget
        }

        do {
            try modelContext.transaction {
                record.builtInDateRange = range
            }
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    private func addWidget(_ widget: DashboardWidget) {
        guard !placements.contains(where: { $0.widgetID == widget.id }) else { return }

        let nextPosition = (placements.last?.position ?? -1) + 1
        withAnimation {
            modelContext.insert(DashboardWidgetPlacement(widgetID: widget.id, position: nextPosition))
            saveChanges()
        }
    }

    private func removeWidget(_ widget: DashboardWidget) {
        guard let placement = placements.first(where: { $0.widgetID == widget.id }) else { return }

        withAnimation {
            modelContext.delete(placement)
            saveChanges()
        }
    }

    private func deleteWidget(_ definition: DashboardWidgetDefinition) throws {
        let id = definition.id.uuidString
        guard let record = records.first(where: { $0.id == id }),
              case .custom? = record.widget
        else { throw DashboardWidgetLibraryError.invalidWidget }

        do {
            try withAnimation {
                try modelContext.transaction {
                    for placement in placements where placement.widgetID == id {
                        modelContext.delete(placement)
                    }

                    modelContext.delete(record)
                }
            }
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    private func moveWidget(_ sourceID: String, to targetID: String) {
        guard let source = placements.firstIndex(where: { $0.widgetID == sourceID }),
              let target = placements.firstIndex(where: { $0.widgetID == targetID }),
              source != target
        else { return }

        var reordered = placements
        let moved = reordered.remove(at: source)
        reordered.insert(moved, at: target)
        for (position, placement) in reordered.enumerated() where placement.position != position {
            placement.position = position
        }
        saveChanges()
    }

    private func saveChanges() {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            showSaveError = true
        }
    }
}

private nonisolated struct DashboardWidgetDrag: Codable, Transferable {
    let widgetID: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
            .visibility(.ownProcess)
    }
}

private enum WidgetEditorDestination: Hashable {
    case create(DashboardWidgetType)
    case edit(DashboardWidgetDefinition)
}
