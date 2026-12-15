import SwiftData
import SwiftUI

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
                                    if case .custom(let definition) = widget {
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
                        }
                        .reorderable()
                    }
                    .reorderContainer(for: DashboardWidget.self) { difference in
                        apply(difference)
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
        case .builtIn(let builtIn):
            BuiltInDashboardWidgetCard(widget: builtIn, activity: activity)
        case .custom(let definition):
            let evaluator = DashboardWidgetEvaluator(currency: activity.currency)
            DashboardWidgetCard(widget: definition,
                                result: evaluator.evaluate(definition, transactions: transactions, now: today),
                                currency: activity.currency)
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

    private func apply(_ difference: ReorderDifference<DashboardWidget.ID, ReorderableSingleCollectionIdentifier>) {
        let sourceIDs = Set(difference.sources)
        let moved = difference.sources.compactMap { id in placements.first { $0.widgetID == id } }
        guard !moved.isEmpty else { return }

        var reordered = placements.filter { !sourceIDs.contains($0.widgetID) }
        switch difference.destination.position {
        case .before(let destinationID):
            let index = reordered.firstIndex { $0.widgetID == destinationID } ?? reordered.endIndex
            reordered.insert(contentsOf: moved, at: index)
        case .end:
            reordered.append(contentsOf: moved)
        }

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

private enum WidgetEditorDestination: Hashable {
    case create(DashboardWidgetType)
    case edit(DashboardWidgetDefinition)
}
