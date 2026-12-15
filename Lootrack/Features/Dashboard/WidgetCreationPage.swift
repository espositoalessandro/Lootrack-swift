import SwiftUI

struct WidgetCreationPage: View {
    @Environment(\.dismiss) private var dismiss

    let type: DashboardWidgetType
    let currency: Currency

    @State private var draft = WidgetDraft()
    @State private var editingValue: WidgetValueDraft?
    @State private var showDiscardConfirmation = false
    @State private var showSaveConfirmation = false

    private var canSave: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !draft.values.isEmpty
    }

    var body: some View {
        Form {
            Section {
                preview
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } header: {
                Text("Preview")
            } footer: {
                Text("Illustrative data only. This preview does not use your transactions.")
            }

            Section("General") {
                TextField("Title", text: $draft.title)

                if type == .chart {
                    Picker("Group By", selection: $draft.grouping) {
                        ForEach(WidgetGrouping.allCases, id: \.self) { grouping in
                            Text(grouping.rawValue.capitalized)
                                .tag(grouping)
                        }
                    }
                }
            }

            Section {
                ForEach(draft.values) { value in
                    valueRow(value)
                }
                .onMove { offsets, destination in
                    draft.values.move(fromOffsets: offsets, toOffset: destination)
                }
                .onDelete { offsets in
                    draft.remove(at: offsets)
                }

                Button {
                    editingValue = WidgetValueDraft()
                } label: {
                    Label("Add Value", systemImage: "plus.circle.fill")
                }
            } header: {
                Text("Values")
            } footer: {
                Text("Add or subtract values to calculate the widget. Use Edit to rearrange them.")
            }
        }
        .navigationTitle(type == .numeric ? Text("New Numeric Widget") : Text("New Chart Widget"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    if draft == WidgetDraft() {
                        dismiss()
                    } else {
                        showDiscardConfirmation = true
                    }
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                EditButton()
                    .disabled(draft.values.isEmpty)
            }

            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    showSaveConfirmation = true
                }
                .disabled(!canSave)
            }
        }
        .sheet(item: $editingValue) { value in
            WidgetValueForm(value: value, currency: currency) { updatedValue in
                draft.save(updatedValue)
            }
        }
        .confirmationDialog("Discard this widget?",
                            isPresented: $showDiscardConfirmation,
                            titleVisibility: .visible)
        {
            Button("Discard Changes", role: .destructive) {
                dismiss()
            }

            Button("Keep Editing", role: .cancel) {}
        }
        .alert("Prototype Complete", isPresented: $showSaveConfirmation) {
            Button("Return to Dashboard") {
                dismiss()
            }

            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("The widget is not saved in this prototype.")
        }
    }

    private var preview: some View {
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let definition = DashboardWidgetDefinition(
            title: title.isEmpty ? String(localized: "Untitled Widget") : title,
            type: type,
            primaryValue: WidgetValue(),
            grouping: type == .chart ? draft.grouping : nil
        )

        return DashboardGridLayout(spans: [definition.width.rawValue]) {
            DashboardWidgetCard(widget: definition,
                                result: draft.sampleResult(type: type, currency: currency),
                                currency: currency)
        }
    }

    private func valueRow(_ value: WidgetValueDraft) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let index = draft.values.firstIndex(where: { $0.id == value.id }),
               index > 0
            {
                Picker("Operation", selection: operationBinding(for: value.id)) {
                    Text("+").tag(WidgetOperation.add)
                    Text("−").tag(WidgetOperation.subtract)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Operation")
            }

            Button {
                editingValue = value
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(value.title)
                            .foregroundStyle(.primary)

                        Text(value.summary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func operationBinding(for id: UUID) -> Binding<WidgetOperation> {
        Binding {
            guard let index = draft.values.firstIndex(where: { $0.id == id }),
                  index > 0
            else { return .add }

            return draft.operations[index - 1]
        } set: { operation in
            guard let index = draft.values.firstIndex(where: { $0.id == id }),
                  index > 0
            else { return }

            draft.operations[index - 1] = operation
        }
    }
}
