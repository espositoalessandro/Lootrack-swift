import SwiftUI

struct AddDashboardWidgetSheet: View {
    @Environment(\.dismiss) private var dismiss

    let widgets: [DashboardWidget]
    let transactions: [Transaction]
    let currency: Currency
    let onAdd: (DashboardWidget) -> Void
    let onCreateNumeric: () -> Void
    let onCreateChart: () -> Void
    let onEdit: (DashboardWidgetDefinition) -> Void
    let onDelete: (DashboardWidgetDefinition) throws -> Void

    @State private var widgetToDelete: DashboardWidgetDefinition?
    @State private var showDeleteConfirmation = false
    @State private var showDeleteError = false

    private var builtIns: [BuiltInDashboardWidget] {
        let availableIDs = Set(widgets.map(\.id))
        return BuiltInDashboardWidget.allCases.filter { availableIDs.contains($0.id) }
    }

    private var customWidgets: [DashboardWidgetDefinition] {
        widgets.compactMap { widget in
            if case .custom(let definition) = widget { return definition }
            return nil
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        let evaluator = DashboardWidgetEvaluator(currency: currency)

        NavigationStack {
            ScrollView {
                if widgets.isEmpty {
                    ContentUnavailableView(
                        "No Widgets Available",
                        systemImage: "rectangle.3.group",
                        description: Text("Create a new widget or remove one from the Dashboard.")
                    )
                    .padding(.top, 80)
                } else {
                    VStack(spacing: 12) {
                        ForEach(builtIns) { widget in
                            builtInRow(widget)
                        }
                        DashboardGridLayout(spans: customWidgets.map(\.width.rawValue)) {
                            ForEach(customWidgets) { widget in
                                Button {
                                    add(.custom(widget))
                                } label: {
                                    DashboardWidgetCard(widget: widget,
                                                        result: evaluator.evaluate(widget, transactions: transactions),
                                                        currency: currency)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button {
                                        onEdit(widget)
                                    } label: {
                                        Label("Edit Widget", systemImage: "pencil")
                                    }

                                    Button(role: .destructive) {
                                        widgetToDelete = widget
                                        showDeleteConfirmation = true
                                    } label: {
                                        Label("Delete Widget", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Add Widget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    createWidgetMenu
                }
            }
            .confirmationDialog("Delete Widget?",
                                isPresented: $showDeleteConfirmation,
                                titleVisibility: .visible,
                                presenting: widgetToDelete)
            { definition in
                Button("Delete Widget", role: .destructive) {
                    do {
                        try onDelete(definition)
                    } catch {
                        showDeleteError = true
                    }
                }

                Button("Cancel", role: .cancel) {}
            } message: { definition in
                Text("“\(definition.title)” will be permanently deleted from the widget library and dashboard. Your transactions will not be affected.")
            }
            .alert("Widget Could Not Be Deleted", isPresented: $showDeleteError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Try again.")
            }
        }
    }

    private func builtInRow(_ widget: BuiltInDashboardWidget) -> some View {
        Button {
            add(.builtIn(widget))
        } label: {
            HStack(spacing: 12) {
                Label {
                    Text(widget.title)
                } icon: {
                    Image(systemName: widget.symbol)
                        .foregroundStyle(.tint)
                }
                Spacer()
                Image(systemName: "plus.circle.fill")
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
            .padding(16)
            .background(.thinMaterial, in: .rect(cornerRadius: 16))
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private func add(_ widget: DashboardWidget) {
        onAdd(widget)
        dismiss()
    }

    private var createWidgetMenu: some View {
        Menu {
            Button {
                onCreateNumeric()
            } label: {
                Label("Numeric", systemImage: "number")
            }

            Button {
                onCreateChart()
            } label: {
                Label("Chart", systemImage: "chart.xyaxis.line")
            }
        } label: {
            Image(systemName: "plus")
        }
        .accessibilityLabel("Create Widget")
    }
}
