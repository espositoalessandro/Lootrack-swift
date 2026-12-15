import SwiftUI

struct WidgetCreationPage: View {
    @Environment(\.dismiss) private var dismiss

    let type: DashboardWidgetType
    let currency: Currency

    @State private var draft = WidgetDraft()
    @State private var editingValue: WidgetValueDraft?
    @State private var showDiscardConfirmation = false
    @State private var showSaveConfirmation = false
    @State private var targetedValueID: UUID?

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
                ForEach(draft.values.indices, id: \.self) { index in
                    if index > 0 {
                        operationRow(at: index - 1)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }

                    let value = draft.values[index]

                    valueRow(value)
                        .id(value.id)
                        .swipeActions {
                            Button(role: .destructive) {
                                removeValue(value.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                }

                Button {
                    editingValue = WidgetValueDraft()
                } label: {
                    Label("Add Value", systemImage: "plus.circle.fill")
                }
            } header: {
                Text("Values")
            } footer: {
                Text("Drag values to rearrange them. Operators stay in place.")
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

    private func operationRow(at index: Int) -> some View {
        Picker("Operation", selection: $draft.operations[index]) {
            Text("+").tag(WidgetOperation.add)
            Text("−").tag(WidgetOperation.subtract)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel("Operation")
        .frame(width: 100)
        .frame(maxWidth: .infinity)
    }

    private func valueRow(_ value: WidgetValueDraft) -> some View {
        HStack(spacing: 12) {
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

            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .draggable(value.id.uuidString)
                .accessibilityLabel("Reorder value")
        }
        .contentShape(Rectangle())
        .background {
            if targetedValueID == value.id {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.accentColor.opacity(0.12))
            }
        }
        .dropDestination(for: String.self) { items, _ in
            guard let item = items.first,
                  let sourceID = UUID(uuidString: item)
            else { return false }

            return moveValue(sourceID, to: value.id)
        } isTargeted: { isTargeted in
            if isTargeted {
                targetedValueID = value.id
            } else if targetedValueID == value.id {
                targetedValueID = nil
            }
        }
        .contextMenu {
            let index = draft.values.firstIndex(where: { $0.id == value.id })

            if let index, index > 0 {
                Button {
                    _ = moveValue(value.id, to: draft.values[index - 1].id)
                } label: {
                    Label("Move Up", systemImage: "arrow.up")
                }
            }

            if let index, index + 1 < draft.values.count {
                Button {
                    _ = moveValue(value.id, to: draft.values[index + 1].id)
                } label: {
                    Label("Move Down", systemImage: "arrow.down")
                }
            }

            Button(role: .destructive) {
                removeValue(value.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    @discardableResult
    private func moveValue(_ sourceID: UUID, to targetID: UUID) -> Bool {
        guard let source = draft.values.firstIndex(where: { $0.id == sourceID }),
              let target = draft.values.firstIndex(where: { $0.id == targetID }),
              source != target
        else { return false }

        withAnimation {
            let value = draft.values.remove(at: source)
            draft.values.insert(value, at: target)
        }

        return true
    }

    private func removeValue(_ id: UUID) {
        guard let index = draft.values.firstIndex(where: { $0.id == id })
        else { return }

        withAnimation {
            draft.remove(at: IndexSet(integer: index))
        }
    }
}
